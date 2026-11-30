import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

enum ReaderScanState { idle, waiting, detected, timedOut, cancelled, error }

class ReaderHealthStatus {
  const ReaderHealthStatus({
    required this.wifiConnected,
    required this.readerReady,
    required this.paired,
  });

  final bool wifiConnected;
  final bool readerReady;
  final bool paired;

  bool get available => wifiConnected && readerReady && paired;
}

class ReaderStatus {
  const ReaderStatus({
    required this.connected,
    required this.activeSessionId,
    required this.scanState,
    this.cardReference,
    this.rawUid,
    this.eventId,
    this.deviceTimestamp,
    this.message,
  });

  final bool connected;
  final String? activeSessionId;
  final ReaderScanState scanState;
  final String? cardReference;
  final String? rawUid;
  final String? eventId;
  final String? deviceTimestamp;
  final String? message;
}

/// Client for the ESP32's local-network reader API. It never sends AWS tokens
/// to the reader; the caller sends the detected reference to AWS separately.
class Esp32Service {
  Esp32Service({http.Client? client, String? certificatePin})
    : _client = client ?? _createPinnedClient(certificatePin);

  final http.Client _client;
  static const Duration _requestTimeout = Duration(seconds: 5);

  static http.Client _createPinnedClient(String? certificatePin) {
    final normalizedPin = _normalizeCertificatePin(certificatePin);
    final ioClient = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    ioClient.badCertificateCallback = (certificate, host, port) {
      if (normalizedPin == null) return false;
      final fingerprint = sha256.convert(certificate.der).toString().toUpperCase();
      return fingerprint == normalizedPin;
    };
    return IOClient(ioClient);
  }

  static String? _normalizeCertificatePin(String? pin) {
    if (pin == null) return null;
    final normalized = pin.replaceAll(':', '').replaceAll(' ', '').toUpperCase();
    return RegExp(r'^[A-F0-9]{64}$').hasMatch(normalized) ? normalized : null;
  }

  Uri _uri(String baseUrl, String path) {
    final normalized = baseUrl.trim().replaceFirst(RegExp(r'/$'), '');
    final base = Uri.parse(normalized);
    if (base.scheme != 'https' ||
        !_isLocalHost(base.host) ||
        base.userInfo.isNotEmpty ||
        base.hasFragment) {
      throw const FormatException(
        'Use HTTPS and enter the ESP32 host or IP on the same local Wi-Fi network.',
      );
    }
    return Uri.parse('$normalized$path');
  }

  bool _isLocalHost(String host) {
    final lowerHost = host.toLowerCase();
    if (lowerHost == 'localhost' ||
        lowerHost.endsWith('.local') ||
        lowerHost == '::1' ||
        lowerHost.startsWith('fe80:') ||
        lowerHost.startsWith('fc') ||
        lowerHost.startsWith('fd')) {
      return true;
    }
    final octets = lowerHost.split('.');
    if (octets.length != 4) return false;
    final values = octets.map(int.tryParse).toList();
    if (values.any((value) => value == null || value < 0 || value > 255)) {
      return false;
    }
    final first = values[0]!;
    final second = values[1]!;
    return first == 10 ||
        (first == 192 && second == 168) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 169 && second == 254);
  }

  Future<http.Response> _requestWithRetry(
    Future<http.Response> Function() request, {
    bool retryable = true,
    Duration? requestTimeout,
  }) async {
    final maxAttempts = retryable ? 2 : 1;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final response = await request().timeout(requestTimeout ?? _requestTimeout);
        if (response.statusCode < 500 || attempt == maxAttempts - 1) {
          return response;
        }
      } on TimeoutException {
        if (attempt == maxAttempts - 1) rethrow;
      } on http.ClientException {
        if (attempt == maxAttempts - 1) rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    throw StateError('Reader retry loop ended unexpectedly.');
  }

  Map<String, String> _headers(String readerToken) => {
    'Content-Type': 'application/json',
    if (readerToken.trim().isNotEmpty) 'X-Reader-Token': readerToken.trim(),
  };

  Future<bool> healthCheck(String baseUrl, String readerToken) async {
    final health = await getHealth(baseUrl, readerToken);
    return health.available;
  }

  Future<ReaderHealthStatus> getHealth(
    String baseUrl,
    String readerToken,
  ) async {
    final response = await _requestWithRetry(
      () =>
          _client.get(_uri(baseUrl, '/health'), headers: _headers(readerToken)),
    );
    if (response.statusCode != 200) {
      throw ReaderException(_message(response));
    }
    final body = _json(response);
    final legacyResponse = body['wifi'] == true && body['reader'] == true;
    return ReaderHealthStatus(
      wifiConnected: body['wifiConnected'] == true || legacyResponse,
      readerReady: body['readerReady'] == true || legacyResponse,
      paired: body['paired'] == true || legacyResponse,
    );
  }

  Future<String> pairReader({
    required String baseUrl,
    required String pairingCode,
  }) async {
    final response = await _requestWithRetry(
      () => _client.post(
        _uri(baseUrl, '/pair'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'pairingCode': pairingCode}),
      ),
      retryable: false,
    );
    final body = _json(response);
    if (response.statusCode != 200 || body['status'] != 'PAIRED') {
      throw ReaderException(
        body['message']?.toString() ?? 'ESP32 pairing was rejected.',
      );
    }
    final token = body['readerToken'];
    if (token is! String || token.length < 32) {
      throw const FormatException('ESP32 returned an invalid pairing token.');
    }
    return token;
  }

  Future<ReaderStatus> startScan({
    required String baseUrl,
    required String readerToken,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    var response = await _requestWithRetry(
      () => _client.post(
        _uri(baseUrl, '/scan/start'),
        headers: _headers(readerToken),
        body: jsonEncode({'timeoutSeconds': timeout.inSeconds}),
      ),
      retryable: false,
    );
    if (response.statusCode == 404 || response.statusCode == 405) {
      response = await _requestWithRetry(
        () => _client.post(
          _uri(baseUrl, '/scan'),
          headers: _headers(readerToken),
          body: jsonEncode({'timeoutSeconds': timeout.inSeconds}),
        ),
        retryable: false,
        requestTimeout: timeout + const Duration(seconds: 5),
      );
    }
    return _fromResponse(response);
  }

  Future<ReaderStatus> scanStatus({
    required String baseUrl,
    required String readerToken,
    required String sessionId,
  }) async {
    final response = await _requestWithRetry(
      () => _client.get(
        _uri(
          baseUrl,
          '/scan/status?sessionId=${Uri.encodeQueryComponent(sessionId)}',
        ),
        headers: _headers(readerToken),
      ),
    );
    return _fromResponse(response);
  }

  Future<void> cancelScan({
    required String baseUrl,
    required String readerToken,
    required String sessionId,
  }) async {
    final response = await _requestWithRetry(
      () => _client.post(
        _uri(baseUrl, '/scan/cancel'),
        headers: _headers(readerToken),
        body: jsonEncode({'sessionId': sessionId}),
      ),
      retryable: false,
    );
    if (response.statusCode != 200) {
      throw ReaderException(_message(response));
    }
  }

  Future<void> acknowledgeEvent({
    required String baseUrl,
    required String readerToken,
    required String eventId,
  }) async {
    final response = await _requestWithRetry(
      () => _client.post(
        _uri(baseUrl, '/events/ack'),
        headers: _headers(readerToken),
        body: jsonEncode({'eventId': eventId}),
      ),
      retryable: false,
    );
    if (response.statusCode != 200) {
      throw ReaderException(_message(response));
    }
  }

  void dispose() => _client.close();

  ReaderStatus _fromResponse(http.Response response) {
    final body = _json(response);
    final errorMessage = body['message']?.toString() ?? body['error']?.toString();
    if (response.statusCode == 408 ||
        response.statusCode == 504 ||
        errorMessage?.toLowerCase().contains('timeout') == true) {
      return ReaderStatus(
        connected: true,
        activeSessionId: body['sessionId']?.toString(),
        scanState: ReaderScanState.timedOut,
        message: errorMessage ?? 'RFID scan timed out.',
      );
    }
    if (response.statusCode >= 400) {
      throw ReaderException(errorMessage ?? _message(response));
    }
    final status =
        body['status']?.toString() ??
        (body['success'] == true ? 'CARD_DETECTED' : 'ERROR');
    return ReaderStatus(
      connected: true,
      activeSessionId: body['sessionId']?.toString(),
      scanState: switch (status) {
        'WAITING_FOR_CARD' => ReaderScanState.waiting,
        'CARD_DETECTED' => ReaderScanState.detected,
        'TIMED_OUT' => ReaderScanState.timedOut,
        'CANCELLED' => ReaderScanState.cancelled,
        'IDLE' => ReaderScanState.idle,
        _ => ReaderScanState.error,
      },
      cardReference: body['cardReference']?.toString(),
      rawUid: body['uid']?.toString(),
      eventId: body['eventId']?.toString(),
      deviceTimestamp: body['timestamp']?.toString(),
      message: errorMessage,
    );
  }

  Map<String, dynamic> _json(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const FormatException('Reader response is not a JSON object.');
    } on FormatException catch (error) {
      throw ReaderException(error.message);
    }
  }

  String _message(http.Response response) =>
      'Reader request failed (${response.statusCode}).';
}

class ReaderException implements Exception {
  ReaderException(this.message);
  final String message;

  @override
  String toString() => message;
}

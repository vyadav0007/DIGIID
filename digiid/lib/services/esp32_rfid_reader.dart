import 'dart:async';

import 'esp32_service.dart';
import 'rfid_reader.dart';

class Esp32RfidReader implements RfidReader {
  Esp32RfidReader({
    required this.service,
    required this.baseUrl,
    required this.readerToken,
  });

  final Esp32Service service;
  final String baseUrl;
  final String readerToken;
  String? _sessionId;
  ReaderStatus? _initialResult;
  Duration _scanTimeout = const Duration(seconds: 30);
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    _initialized = true;
  }

  @override
  Future<RfidConnectionStatus> checkConnection() async {
    if (!_initialized) await initialize();
    try {
      final connected = await service.healthCheck(baseUrl, readerToken);
      return connected
          ? const RfidConnectionStatus(RfidConnectionState.connected)
          : const RfidConnectionStatus(
              RfidConnectionState.unavailable,
              message: 'ESP32 reader is unavailable or not ready.',
            );
    } on FormatException catch (error) {
      return RfidConnectionStatus(
        RfidConnectionState.unavailable,
        message: error.message,
      );
    } on ReaderException catch (error) {
      return RfidConnectionStatus(
        RfidConnectionState.unavailable,
        message: error.message,
      );
    } on TimeoutException {
      return const RfidConnectionStatus(
        RfidConnectionState.networkError,
        message: 'Timed out connecting to the ESP32 reader.',
      );
    } catch (error) {
      return RfidConnectionStatus(
        RfidConnectionState.networkError,
        message: 'Could not connect to the ESP32 reader: $error',
      );
    }
  }

  @override
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _scanTimeout = timeout;
    _scanStartedAtValue = DateTime.now();
    _sessionId = null;
    _initialResult = null;
    final status = await service.startScan(
      baseUrl: baseUrl,
      readerToken: readerToken,
      timeout: timeout,
    );
    _sessionId = status.activeSessionId;
    if (status.scanState != ReaderScanState.waiting) {
      _initialResult = status;
    }
  }

  @override
  Future<RfidScanResult> cancelScan() async {
    final sessionId = _sessionId;
    if (sessionId == null) {
      return const RfidScanResult(
        state: RfidScanState.cancelled,
        message: 'There is no active reader session.',
      );
    }
    try {
      await service.cancelScan(
        baseUrl: baseUrl,
        readerToken: readerToken,
        sessionId: sessionId,
      );
      return const RfidScanResult(
        state: RfidScanState.cancelled,
        message: 'RFID scan cancelled.',
      );
    } on TimeoutException {
      return const RfidScanResult(
        state: RfidScanState.networkError,
        message: 'Timed out cancelling the RFID scan.',
      );
    } on ReaderException catch (error) {
      return RfidScanResult(
        state: RfidScanState.error,
        message: 'Could not cancel the RFID scan: ${error.message}',
      );
    } catch (error) {
      return RfidScanResult(
        state: RfidScanState.networkError,
        message: 'Could not cancel the RFID scan: $error',
      );
    } finally {
      _sessionId = null;
    }
  }

  @override
  Future<RfidScanResult> getScanResult() async {
    final initialResult = _initialResult;
    final sessionId = _sessionId;
    if (initialResult == null && sessionId == null) {
      return const RfidScanResult(
        state: RfidScanState.error,
        message: 'No active RFID scan. Start a scan before checking its result.',
      );
    }
    try {
      final response = initialResult ??
          await service.scanStatus(
            baseUrl: baseUrl,
            readerToken: readerToken,
            sessionId: sessionId!,
          );
      _initialResult = null;
      switch (response.scanState) {
        case ReaderScanState.waiting:
          if (DateTime.now().difference(_scanStartedAt) >= _scanTimeout) {
            return const RfidScanResult(
              state: RfidScanState.timedOut,
              message: 'RFID scan timed out.',
            );
          }
          return RfidScanResult(
            state: RfidScanState.waiting,
            message: response.message,
          );
        case ReaderScanState.detected:
          final reference =
              response.cardReference?.trim().toUpperCase() ??
              RfidSafety.referenceFromRawUid(response.rawUid);
          if (reference == null || !RfidSafety.isValidReference(reference)) {
            return const RfidScanResult(
              state: RfidScanState.invalidUid,
              message: 'Reader returned an invalid card reference.',
            );
          }
          return RfidScanResult(
            state: RfidScanState.detected,
            cardReference: reference,
            cardUid: RfidSafety.normalizeUid(response.rawUid) ??
                _uidFromReference(reference),
            eventId: response.eventId,
            deviceTimestamp: response.deviceTimestamp,
            message: response.message,
          );
        case ReaderScanState.timedOut:
          return RfidScanResult(
            state: RfidScanState.timedOut,
            message: response.message ?? 'RFID scan timed out.',
          );
        case ReaderScanState.cancelled:
          return RfidScanResult(
            state: RfidScanState.cancelled,
            message: response.message ?? 'RFID scan cancelled.',
          );
        case ReaderScanState.idle:
          return RfidScanResult(
            state: RfidScanState.unavailable,
            message: response.message ?? 'ESP32 reader is not scanning.',
          );
        case ReaderScanState.error:
          return RfidScanResult(
            state: RfidScanState.error,
            message: response.message ?? 'ESP32 reader reported an error.',
          );
      }
    } on TimeoutException {
      return const RfidScanResult(
        state: RfidScanState.networkError,
        message: 'Timed out retrieving the RFID scan result.',
      );
    } on ReaderException catch (error) {
      return RfidScanResult(
        state: RfidScanState.error,
        message: error.message,
      );
    } catch (error) {
      return RfidScanResult(
        state: RfidScanState.networkError,
        message: 'Could not retrieve the RFID scan result: $error',
      );
    }
  }

  DateTime get _scanStartedAt => _scanStartedAtValue ?? DateTime.now();
  DateTime? _scanStartedAtValue;

  String? _uidFromReference(String reference) =>
      RfidSafety.normalizeUid(reference.replaceFirst(RegExp(r'^RF-'), ''));
}

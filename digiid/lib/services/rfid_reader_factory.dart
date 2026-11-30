import 'package:flutter/foundation.dart';

import 'esp32_rfid_reader.dart';
import 'esp32_service.dart';
import 'mock_rfid_reader.dart';
import 'rfid_reader.dart';

class RfidReaderFactory {
  static const String mode = String.fromEnvironment(
    'RFID_READER',
    defaultValue: 'mock',
  );
  static const String baseUrl = String.fromEnvironment('RFID_READER_BASE_URL');

  static RfidReader create({
    Esp32Service? esp32Service,
    String readerMode = mode,
    String readerBaseUrl = baseUrl,
    String token = '',
    String certificatePin = '',
    bool production = kReleaseMode,
  }) {
    if (production && readerMode != 'esp32') {
      throw StateError(
        'Production builds require --dart-define=RFID_READER=esp32; simulation is disabled.',
      );
    }

    switch (readerMode) {
      case 'mock':
        return MockRfidReader();
      case 'esp32':
        if (readerBaseUrl.trim().isEmpty || token.trim().isEmpty) {
          throw StateError(
            'ESP32 mode requires a local address and a paired reader token.',
          );
        }
        if (production &&
            !RegExp(r'^(?:[A-Fa-f0-9]{64}|(?:[A-Fa-f0-9]{2}:){31}[A-Fa-f0-9]{2})$')
                .hasMatch(certificatePin.trim())) {
          throw StateError(
            'Production ESP32 connections require the reader SHA-256 certificate fingerprint.',
          );
        }
        final uri = Uri.tryParse(readerBaseUrl.trim());
        if (uri == null ||
            !uri.hasAuthority ||
            (uri.scheme != 'http' && uri.scheme != 'https')) {
          throw StateError(
            'ESP32 reader URL must be an absolute HTTPS URL.',
          );
        }
        if (uri.scheme != 'https') {
          throw StateError(
            'ESP32 reader connections require HTTPS with a pinned certificate.',
          );
        }
        return Esp32RfidReader(
          service: esp32Service ??
              Esp32Service(certificatePin: certificatePin),
          baseUrl: readerBaseUrl,
          readerToken: token,
        );
      default:
        throw StateError('Unsupported RFID_READER mode "$readerMode".');
    }
  }
}

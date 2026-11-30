import 'dart:convert';

import 'package:digiid/services/esp32_rfid_reader.dart';
import 'package:digiid/services/esp32_service.dart';
import 'package:digiid/services/mock_rfid_reader.dart';
import 'package:digiid/services/rfid_reader.dart';
import 'package:digiid/services/rfid_reader_factory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('RFID reader abstraction', () {
    test('normalizes UID forms and accepts only 4, 7, or 10 bytes', () {
      expect(RfidSafety.normalizeUid('63:24:CB:F5'), '63:24:CB:F5');
      expect(RfidSafety.normalizeUid('63:24:cb:f5'), '63:24:CB:F5');
      expect(RfidSafety.normalizeUid('63 24 CB F5'), '63:24:CB:F5');
      expect(RfidSafety.normalizeUid('6324CBF5'), '63:24:CB:F5');
      expect(RfidSafety.normalizeUid('00112233445566'), '00:11:22:33:44:55:66');
      expect(
        RfidSafety.normalizeUid('00112233445566778899'),
        '00:11:22:33:44:55:66:77:88:99',
      );
      for (final invalid in [
        '63::24:CB:F5',
        '63:2:CB:F5',
        '63:24-GG-F5',
        '6324CB',
        '001122334455',
      ]) {
        expect(RfidSafety.normalizeUid(invalid), isNull);
      }
    });

    test('development factory defaults to an explicit mock reader', () {
      expect(RfidReaderFactory.mode, 'mock');
      expect(RfidReaderFactory.create(), isA<MockRfidReader>());
    });

    test(
      'production configuration refuses mock and incomplete ESP32 modes',
      () {
        expect(
          () => RfidReaderFactory.create(readerMode: 'mock', production: true),
          throwsStateError,
        );
        expect(
          () => RfidReaderFactory.create(readerMode: 'esp32', production: true),
          throwsStateError,
        );
        expect(
          () => RfidReaderFactory.create(
            readerMode: 'esp32',
            readerBaseUrl: 'https://192.168.1.25',
            token: ' ',
            production: true,
          ),
          throwsStateError,
        );
        expect(
          () => RfidReaderFactory.create(
            readerMode: 'esp32',
            readerBaseUrl: 'https://192.168.1.25',
            token: 'test-token',
            production: true,
          ),
          throwsStateError,
        );
        expect(
          () => RfidReaderFactory.create(
            readerMode: 'esp32',
            readerBaseUrl: 'https://reader.example.test',
            token: 'test-token',
            production: true,
          ),
          throwsStateError,
        );
        expect(
          () => RfidReaderFactory.create(
            readerMode: 'esp32',
            readerBaseUrl: 'not-a-url',
            token: 'test-token',
            production: false,
          ),
          throwsStateError,
        );
      },
    );

    test(
      'configured ESP32 selection creates the adapter without hardware access',
      () {
        final reader = RfidReaderFactory.create(
          readerMode: 'esp32',
          readerBaseUrl: 'https://192.168.1.25',
          token: 'test-token',
          production: false,
          esp32Service: Esp32Service(
            client: MockClient((_) async => http.Response('{}', 200)),
          ),
        );

        expect(reader, isA<Esp32RfidReader>());
        (reader as Esp32RfidReader).service.dispose();
      },
    );

    test(
      'mock returns a synthetic reference that can never retrieve identity',
      () async {
        final reader = MockRfidReader();
        await reader.initialize();

        expect((await reader.checkConnection()).connected, isTrue);
        await reader.startScan();
        final result = await reader.getScanResult();

        expect(result.state, RfidScanState.detected);
        expect(result.cardReference, 'SYNTHETIC-RFID-0001');
        expect(result.isSimulated, isTrue);
        expect(result.canRetrieveIdentity, isFalse);
        expect(RfidSafety.isSyntheticReference(result.cardReference!), isTrue);
      },
    );

    test('mock cancellation is explicit and simulated', () async {
      final reader = MockRfidReader();
      await reader.startScan();

      final result = await reader.cancelScan();

      expect(result.state, RfidScanState.cancelled);
      expect(result.isSimulated, isTrue);
      expect((await reader.getScanResult()).state, RfidScanState.cancelled);
    });

    test(
      'identity retrieval is allowed only for a valid hardware reference',
      () {
        expect(
          const RfidScanResult(
            state: RfidScanState.detected,
            cardReference: 'RF-11223344',
          ).canRetrieveIdentity,
          isTrue,
        );
        expect(
          const RfidScanResult(
            state: RfidScanState.detected,
            cardReference: 'SYNTHETIC-RFID-0001',
          ).canRetrieveIdentity,
          isFalse,
        );
        expect(
          const RfidScanResult(
            state: RfidScanState.detected,
            cardReference: 'RF-11223344',
            isSimulated: true,
          ).canRetrieveIdentity,
          isFalse,
        );
      },
    );

    test('ESP32 adapter reports unavailable reader health', () async {
      final reader = Esp32RfidReader(
        service: Esp32Service(
          client: MockClient(
            (_) async => http.Response(
              '{"status":"OK","wifiConnected":true,"readerReady":false}',
              200,
            ),
          ),
        ),
        baseUrl: 'https://192.168.1.25',
        readerToken: 'test-token',
      );
      await reader.initialize();

      final result = await reader.checkConnection();

      expect(result.state, RfidConnectionState.unavailable);
      reader.service.dispose();
    });

    test(
      'ESP32 adapter classifies a malformed detected UID as invalid',
      () async {
        final reader = _adapterFor(
          MockClient((request) async {
            if (request.url.path == '/scan/start') {
              return http.Response(
                '{"status":"WAITING_FOR_CARD","sessionId":"s-1"}',
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'status': 'CARD_DETECTED',
                'sessionId': 's-1',
                'cardReference': 'bad uid!',
              }),
              200,
            );
          }),
        );
        await reader.initialize();
        await reader.startScan();

        final result = await reader.getScanResult();

        expect(result.state, RfidScanState.invalidUid);
        expect(result.canRetrieveIdentity, isFalse);
        reader.service.dispose();
      },
    );

    test('ESP32 adapter accepts the current firmware health response', () async {
      final reader = _adapterFor(
        MockClient(
          (_) async => http.Response(
            '{"project":"DIGIID","device":"ESP32-RFID","wifi":true,"reader":true}',
            200,
          ),
        ),
      );
      await reader.initialize();

      expect((await reader.checkConnection()).connected, isTrue);
      reader.service.dispose();
    });

    test(
      'ESP32 adapter converts the firmware raw UID to backend RF-hex',
      () async {
        final reader = _adapterFor(
          MockClient((request) async {
            if (request.url.path == '/scan/start') {
              return http.Response('route not found', 404);
            }
            expect(request.url.path, '/scan');
            return http.Response(
              '{"success":true,"uid":"04a1b2c3","uidLength":4}',
              200,
            );
          }),
        );
        await reader.initialize();
        await reader.startScan();

        final result = await reader.getScanResult();

        expect(result.cardReference, 'RF-04A1B2C3');
        expect(result.canRetrieveIdentity, isTrue);
        reader.service.dispose();
      },
    );

    test(
      'ESP32 timeout and cancellation are returned as distinct states',
      () async {
        var cancelled = false;
        final reader = _adapterFor(
          MockClient((request) async {
            if (request.url.path == '/scan/start') {
              return http.Response(
                '{"status":"WAITING_FOR_CARD","sessionId":"s-2"}',
                200,
              );
            }
            if (request.url.path == '/scan/cancel') {
              cancelled = true;
              return http.Response('{"status":"CANCELLED"}', 200);
            }
            return http.Response('{"status":"TIMED_OUT"}', 200);
          }),
        );
        await reader.initialize();
        await reader.startScan();

        expect((await reader.getScanResult()).state, RfidScanState.timedOut);
        await reader.startScan();
        expect((await reader.cancelScan()).state, RfidScanState.cancelled);
        expect(cancelled, isTrue);
        reader.service.dispose();
      },
    );

    test('ESP32 adapter distinguishes reader network errors', () async {
      final reader = _adapterFor(
        MockClient((_) async => throw http.ClientException('offline')),
      );
      await reader.initialize();

      final result = await reader.checkConnection();

      expect(result.state, RfidConnectionState.networkError);
      reader.service.dispose();
    });

    test('ESP32 adapter reports reader protocol errors separately', () async {
      final reader = _adapterFor(
        MockClient((request) async {
          if (request.url.path == '/scan/start') {
            return http.Response(
              '{"status":"WAITING_FOR_CARD","sessionId":"s-3"}',
              200,
            );
          }
          return http.Response('{"message":"invalid reader token"}', 401);
        }),
      );
      await reader.initialize();
      await reader.startScan();

      final result = await reader.getScanResult();

      expect(result.state, RfidScanState.error);
      expect(result.message, 'invalid reader token');
      reader.service.dispose();
    });
  });
}

Esp32RfidReader _adapterFor(http.Client client) => Esp32RfidReader(
  service: Esp32Service(client: client),
  baseUrl: 'https://192.168.1.25',
  readerToken: 'test-token',
);

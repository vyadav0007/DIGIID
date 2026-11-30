import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:digiid/services/esp32_service.dart';

void main() {
  group('ESP32 reader API', () {
    test('reader pairing returns the provisioned local access token', () async {
      final reader = Esp32Service(
        client: MockClient((request) async {
          expect(request.url.path, '/pair');
          expect(jsonDecode(request.body)['pairingCode'], 'pairing-code');
          return http.Response(
            '{"status":"PAIRED","readerToken":"12345678901234567890123456789012"}',
            200,
          );
        }),
      );

      final token = await reader.pairReader(
        baseUrl: 'https://digiid-reader.local',
        pairingCode: 'pairing-code',
      );

      expect(token, '12345678901234567890123456789012');
      reader.dispose();
    });

    test('health and scan status parse reader responses', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            '{"status":"OK","wifiConnected":true,"readerReady":true,"paired":true}',
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'status': 'CARD_DETECTED',
            'sessionId': 'session-123',
            'cardReference': 'RF-11223344',
          }),
          200,
        );
      });
      final reader = Esp32Service(client: client);

      expect(await reader.healthCheck('https://192.168.1.25', 'token'), isTrue);
      final scan = await reader.scanStatus(
        baseUrl: 'https://192.168.1.25',
        readerToken: 'token',
        sessionId: 'session-123',
      );

      expect(scan.scanState, ReaderScanState.detected);
      expect(scan.cardReference, 'RF-11223344');
      reader.dispose();
    });

    test('scan start sends bounded timeout and returns session id', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/scan/start');
        expect(jsonDecode(request.body)['timeoutSeconds'], 30);
        return http.Response(
          '{"status":"WAITING_FOR_CARD","sessionId":"session-456"}',
          200,
        );
      });
      final reader = Esp32Service(client: client);

      final scan = await reader.startScan(
        baseUrl: 'https://192.168.1.25',
        readerToken: 'token',
      );

      expect(scan.scanState, ReaderScanState.waiting);
      expect(scan.activeSessionId, 'session-456');
      reader.dispose();
    });

    test('cancel request uses the active scan session', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/scan/cancel');
        expect(jsonDecode(request.body)['sessionId'], 'session-456');
        return http.Response('{"status":"CANCELLED"}', 200);
      });
      final reader = Esp32Service(client: client);

      await reader.cancelScan(
        baseUrl: 'https://192.168.1.25',
        readerToken: 'token',
        sessionId: 'session-456',
      );

      reader.dispose();
    });

    test('event acknowledgement uses the matching event ID', () async {
      final reader = Esp32Service(
        client: MockClient((request) async {
          expect(request.url.path, '/events/ack');
          expect(jsonDecode(request.body)['eventId'], 'event-12345678');
          return http.Response('{"status":"ACKNOWLEDGED"}', 200);
        }),
      );

      await reader.acknowledgeEvent(
        baseUrl: 'https://digiid-reader.local',
        readerToken: 'token',
        eventId: 'event-12345678',
      );
      reader.dispose();
    });

    test('failed scan start is not retried as a second scan', () async {
      var attempts = 0;
      final client = MockClient((_) async {
        attempts++;
        return http.Response('{"message":"reader unavailable"}', 503);
      });
      final reader = Esp32Service(client: client);

      await expectLater(
        reader.startScan(baseUrl: 'https://192.168.1.25', readerToken: 'token'),
        throwsA(isA<ReaderException>()),
      );

      expect(attempts, 1);
      reader.dispose();
    });

    test(
      'public reader addresses are rejected before making a request',
      () async {
        final reader = Esp32Service(
          client: MockClient((_) async => http.Response('{}', 200)),
        );

        await expectLater(
          reader.healthCheck('https://example.com', ''),
          throwsFormatException,
        );
        reader.dispose();
      },
    );
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:digiid/models/vault_models.dart';

void main() {
  group('DIGIID Data Models Tests', () {
    test('UserModel serialization and deserialization', () {
      final json = {
        'sub': 'usr-1234',
        'email': 'citizen@digiid.internal',
        'name': 'Ananya Sharma',
        'digiId': 'DID-9842-8810',
        'bloodGroup': 'O+',
        'dateOfBirth': '1998-05-14',
        'phone': '+61 400 123 456',
        'isCardLinked': true,
      };

      final user = UserModel.fromJson(json);
      expect(user.sub, 'usr-1234');
      expect(user.name, 'Ananya Sharma');
      expect(user.isCardLinked, true);
      expect(user.toJson()['digiId'], 'DID-9842-8810');
    });

    test('Missing profile attributes remain absent', () {
      final user = UserModel.fromJson({});

      expect(user.name, isNull);
      expect(user.isCardLinked, isNull);
      expect(user.toJson(), isEmpty);
    });

    test('RfidCardModel reference abstraction', () {
      final card = RfidCardModel(
        cardId: 'CARD-001',
        cardReference: 'RF-9921-X',
        status: 'ACTIVE',
        linkedAt: '2026-11-30T12:00:00Z',
      );

      expect(card.status, 'ACTIVE');
      expect(card.cardReference, 'RF-9921-X');
      expect(card.toJson()['cardId'], 'CARD-001');
    });

    test('Missing card status is never treated as active', () {
      final card = RfidCardModel.fromJson({
        'cardId': 'CARD-ABC123',
        'cardReference': 'RF-11223344',
      });

      expect(card.status, 'UNREGISTERED');
      expect(card.linkedAt, isEmpty);
    });

    test('Selective Access Request granular approvals', () {
      final req = AccessRequestModel(
        requestId: 'req-01',
        organizationName: 'Apollo Hospital',
        purpose: 'Emergency Room Triage',
        requestedFields: ['Name', 'Blood Group', 'Medical Records'],
        approvedFields: {
          'Name': true,
          'Blood Group': true,
          'Medical Records': false,
        },
        status: 'PENDING',
        requestedAt: '2026-11-30T12:00:00Z',
      );

      expect(req.requestedFields.length, 3);
      expect(req.approvedFields['Blood Group'], true);
      expect(req.approvedFields['Medical Records'], false);
    });
  });
}

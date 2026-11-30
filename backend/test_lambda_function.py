import importlib
import io
import json
import sys
import time
import types
import unittest
import uuid
from decimal import Decimal
from types import SimpleNamespace
from unittest.mock import Mock, call, patch


class _TypeSerializer:
    def serialize(self, value):
        if isinstance(value, bool):
            return {'BOOL': value}
        if isinstance(value, str):
            return {'S': value}
        if isinstance(value, (int, float)):
            return {'N': str(value)}
        if value is None:
            return {'NULL': True}
        if isinstance(value, list):
            return {'L': [self.serialize(item) for item in value]}
        if isinstance(value, dict):
            return {'M': {key: self.serialize(item) for key, item in value.items()}}
        raise TypeError(f'Unsupported test DynamoDB value: {type(value)}')


class _ClientError(Exception):
    def __init__(self, response, operation_name):
        super().__init__(operation_name)
        self.response = response


def _load_lambda_module():
    boto3_module = types.ModuleType('boto3')
    boto3_module.resource = Mock(return_value=SimpleNamespace(Table=Mock()))
    boto3_module.client = Mock()
    dynamodb_module = types.ModuleType('boto3.dynamodb')
    dynamodb_module.__path__ = []
    types_module = types.ModuleType('boto3.dynamodb.types')
    types_module.TypeSerializer = _TypeSerializer
    boto3_module.dynamodb = dynamodb_module

    botocore_module = types.ModuleType('botocore')
    botocore_module.__path__ = []
    exceptions_module = types.ModuleType('botocore.exceptions')
    exceptions_module.ClientError = _ClientError
    with patch.dict(sys.modules, {
        'boto3': boto3_module,
        'boto3.dynamodb': dynamodb_module,
        'boto3.dynamodb.types': types_module,
        'botocore': botocore_module,
        'botocore.exceptions': exceptions_module,
    }):
        return importlib.import_module('backend.lambda_function')


lambda_function = _load_lambda_module()


def _event(method, path, *, sub='owner-1', body=None, query=None):
    event = {
        'requestContext': {
            'http': {'method': method, 'path': path},
            'requestId': 'test-request-id',
            'authorizer': {
                'jwt': {
                    'claims': {
                        'sub': sub,
                        'email': f'{sub}@example.test',
                        'email_verified': 'true',
                        'token_use': 'id',
                    }
                }
            },
        }
    }
    if body is not None:
        event['body'] = json.dumps(body)
    if query is not None:
        event['queryStringParameters'] = query
    return event


def _response(result):
    return result['statusCode'], json.loads(result['body'])


class LambdaAuthorizationTests(unittest.TestCase):
    def setUp(self):
        self.table = Mock()
        self.table.meta = SimpleNamespace(client=Mock())
        self.s3 = Mock()
        self.s3.generate_presigned_url.return_value = 'https://signed.example.test/file'
        lambda_function.table = self.table
        lambda_function.s3 = self.s3

    def test_requests_without_verified_cognito_jwt_claims_are_rejected(self):
        event = _event('GET', '/profile')
        event['requestContext'].pop('authorizer')

        status, _ = _response(lambda_function.handler(event, None))

        self.assertEqual(status, 401)
        self.table.get_item.assert_not_called()

    def test_unrecognized_token_use_is_rejected(self):
        event = _event('GET', '/profile')
        event['requestContext']['authorizer']['jwt']['claims']['token_use'] = 'refresh'

        status, _ = _response(lambda_function.handler(event, None))

        self.assertEqual(status, 401)
        self.table.get_item.assert_not_called()

    def test_card_operations_are_scoped_to_authenticated_owner(self):
        self.table.get_item.return_value = {}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/cards/unlink', sub='attacker-1',
            body={'cardId': 'CARD-ABC123'},
        ), None))

        self.assertEqual(status, 404)
        self.table.update_item.assert_not_called()

    def test_registration_normalizes_uid_and_creates_pending_unique_reservation(self):
        self.table.query.return_value = {'Items': []}

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/cards/register',
            body={'uid': '63 24 cb f5', 'label': 'Test reader card'},
        ), None))

        self.assertEqual(status, 201)
        self.assertEqual(payload['status'], 'PENDING_REGISTRATION')
        self.assertEqual(payload['cardUid'], '63:24:CB:F5')
        self.assertEqual(payload['physicalVerificationStatus'], 'PENDING')
        transaction = self.table.meta.client.transact_write_items.call_args.kwargs['TransactItems']
        card_item = transaction[0]['Put']['Item']
        reservation = transaction[1]['Put']['Item']
        self.assertEqual(card_item['status']['S'], 'PENDING_REGISTRATION')
        self.assertEqual(card_item['cardUid']['S'], '63:24:CB:F5')
        self.assertEqual(reservation['PK']['S'], 'CARD#RF-6324CBF5')
        self.assertEqual(reservation['userId']['S'], 'owner-1')

    def test_registration_collision_is_rejected_by_conditional_transaction(self):
        self.table.query.return_value = {'Items': []}
        self.table.meta.client.transact_write_items.side_effect = _ClientError(
            {'Error': {'Code': 'TransactionCanceledException'}},
            'TransactWriteItems',
        )

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/cards/register',
            body={'uid': '63:24:CB:F5', 'label': 'Duplicate'},
        ), None))

        self.assertEqual(status, 409)

    def test_card_activation_requires_physical_verification(self):
        self.table.get_item.return_value = {
            'Item': {'status': 'VERIFIED', 'physicalVerificationStatus': 'VERIFIED'}
        }
        active_status, active = _response(lambda_function.handler(_event(
            'POST', '/cards/activate', body={'cardId': 'CARD-ABC123'},
        ), None))

        self.assertEqual(active_status, 200)
        self.assertEqual(active['status'], 'ACTIVE')
        self.assertEqual(
            self.table.update_item.call_args_list[-2].kwargs['ConditionExpression'],
            '#status = :verified',
        )

    def test_owner_card_requires_scan_session_for_physical_verification(self):
        self.table.query.return_value = {
            'Items': [{'PK': 'USER#owner-1', 'SK': 'CARD#CARD-ABC123'}]
        }
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#owner-1',
                'SK': 'CARD#CARD-ABC123',
                'cardId': 'CARD-ABC123',
                'cardUid': '63:24:CB:F5',
                'cardReference': 'RF-6324CBF5',
                'status': 'PENDING_REGISTRATION',
            }}
        ]
        session_id = str(uuid.uuid4())
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#owner-1',
                'SK': f'SCAN#{session_id}',
                'status': 'OPEN',
                'expiresAt': int(time.time()) + 60,
            }},
            {'Item': {
                'PK': 'USER#owner-1',
                'SK': 'CARD#CARD-ABC123',
                'cardId': 'CARD-ABC123',
                'cardUid': '63:24:CB:F5',
                'cardReference': 'RF-6324CBF5',
                'status': 'PENDING_REGISTRATION',
            }},
        ]

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan',
            body={
                'uid': '63:24:CB:F5',
                'eventId': 'reader-event-0001',
                'sessionId': session_id,
            },
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['status'], 'VERIFIED')
        self.assertEqual(payload['physicalVerificationStatus'], 'VERIFIED')
        self.table.update_item.assert_any_call(
            Key={'PK': 'USER#owner-1', 'SK': 'CARD#CARD-ABC123'},
            UpdateExpression=unittest.mock.ANY,
            ConditionExpression='#status = :pending AND cardUid = :cardUid',
            ExpressionAttributeNames={'#status': 'status'},
            ExpressionAttributeValues=unittest.mock.ANY,
        )

    def test_another_users_pending_card_is_never_physically_verified(self):
        session_id = str(uuid.uuid4())
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#requester-1',
                'SK': f'SCAN#{session_id}',
                'status': 'OPEN',
                'expiresAt': int(time.time()) + 60,
            }},
            {'Item': {
                'PK': 'USER#card-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardId': 'CARD-ABC123',
                'cardUid': '63:24:CB:F5',
                'cardReference': 'RF-6324CBF5',
                'status': 'PENDING_REGISTRATION',
            }},
        ]
        self.table.query.return_value = {
            'Items': [{'PK': 'USER#card-owner', 'SK': 'CARD#CARD-ABC123'}]
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={
                'uid': '63:24:CB:F5',
                'eventId': 'reader-event-0004',
                'sessionId': session_id,
            },
        ), None))

        self.assertEqual(status, 409)
        self.assertEqual(payload['status'], 'PENDING_REGISTRATION')
        self.assertFalse(any(
            call.kwargs.get('Key') == {
                'PK': 'USER#card-owner', 'SK': 'CARD#CARD-ABC123'
            }
            for call in self.table.update_item.call_args_list
        ))

    def test_scan_session_is_created_with_server_expiry_and_is_owner_scoped(self):
        status, created = _response(lambda_function.handler(_event(
            'POST', '/scan-sessions', body={},
        ), None))

        self.assertEqual(status, 201)
        self.assertGreater(created['expiresAt'], int(time.time()))
        stored = self.table.put_item.call_args.kwargs['Item']
        self.assertEqual(stored['PK'], 'USER#owner-1')
        self.assertEqual(stored['SK'], f"SCAN#{created['sessionId']}")
        self.assertEqual(stored['status'], 'OPEN')

        self.table.get_item.return_value = {}
        missing_status, missing = _response(lambda_function.handler(_event(
            'GET', f"/scan-sessions/{created['sessionId']}", sub='another-user',
        ), None))
        self.assertEqual(missing_status, 404)
        self.assertEqual(missing['status'], 'SESSION_NOT_FOUND')

    def test_unverified_card_cannot_be_activated(self):
        self.table.get_item.return_value = {'Item': {'status': 'PENDING_REGISTRATION'}}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/cards/activate', body={'cardId': 'CARD-ABC123'},
        ), None))

        self.assertEqual(status, 409)
        self.table.update_item.assert_not_called()

    def test_card_revocation_marks_record_revoked(self):
        self.table.get_item.return_value = {
            'Item': {'PK': 'USER#owner-1', 'SK': 'CARD#CARD-ABC123', 'status': 'ACTIVE'}
        }
        self.table.query.return_value = {'Items': []}

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/cards/unlink', body={'cardId': 'CARD-ABC123'},
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['status'], 'REVOKED')
        self.table.update_item.assert_any_call(
            Key={'PK': 'USER#owner-1', 'SK': 'CARD#CARD-ABC123'},
            UpdateExpression='SET #status = :revoked, GSI1SK = :gsi, revokedAt = :time',
            ExpressionAttributeNames={'#status': 'status'},
            ExpressionAttributeValues=unittest.mock.ANY,
        )

    def test_permission_updates_are_owner_scoped_and_validated(self):
        self.table.get_item.return_value = {'Item': {'fieldPermissions': {}}}

        status, payload = _response(lambda_function.handler(_event(
            'PUT', '/permissions',
            body={'fieldPermissions': {'name': 'PUBLIC'}},
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['fieldPermissions']['name'], 'PUBLIC')
        self.assertEqual(self.table.put_item.call_args.kwargs['Item']['PK'], 'USER#owner-1')

        invalid_status, _ = _response(lambda_function.handler(_event(
            'PUT', '/permissions',
            body={'fieldPermissions': {'name': []}},
        ), None))
        self.assertEqual(invalid_status, 400)

    def test_missing_permissions_default_to_private(self):
        self.table.get_item.return_value = {}

        status, payload = _response(lambda_function.handler(
            _event('GET', '/permissions'), None,
        ))

        self.assertEqual(status, 200)
        self.assertTrue(
            all(value == 'PRIVATE'
                for value in payload['fieldPermissions'].values())
        )

    def test_permissions_endpoint_serializes_dynamodb_decimal_timestamp(self):
        self.table.get_item.return_value = {
            'Item': {
                'fieldPermissions': {'name': 'PUBLIC'},
                'updatedAt': Decimal('1735689600'),
            }
        }

        status, payload = _response(lambda_function.handler(
            _event('GET', '/permissions'), None,
        ))

        self.assertEqual(status, 200)
        self.assertEqual(payload['updatedAt'], 1735689600)
        self.assertEqual(payload['fieldPermissions']['name'], 'PUBLIC')

    def test_profile_read_returns_only_stored_profile_values(self):
        self.table.get_item.return_value = {
            'Item': {'PK': 'USER#owner-1', 'SK': 'PROFILE', 'name': 'Synthetic Person'}
        }

        status, payload = _response(lambda_function.handler(
            _event('GET', '/profile'), None,
        ))

        self.assertEqual(status, 200)
        self.assertEqual(payload, {'name': 'Synthetic Person'})

    def test_profile_update_persists_only_supplied_editable_fields(self):
        self.table.get_item.return_value = {
            'Item': {'PK': 'USER#owner-1', 'SK': 'PROFILE', 'name': 'Updated Person'}
        }

        status, payload = _response(lambda_function.handler(_event(
            'PUT', '/profile', body={'name': 'Updated Person'},
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['name'], 'Updated Person')
        self.assertEqual(
            self.table.update_item.call_args.kwargs['Key'],
            {'PK': 'USER#owner-1', 'SK': 'PROFILE'},
        )
        self.assertNotIn('email', self.table.update_item.call_args.kwargs['ExpressionAttributeNames'].values())

    def test_consent_request_uses_card_owner_and_verified_requester(self):
        self.table.query.return_value = {
            'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]
        }
        self.table.get_item.return_value = {
            'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }
        }

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/access/request', sub='requester-1',
            body={
                'cardReference': 'RF-11223344',
                'requestedFields': ['name'],
                'requestedDocuments': [],
                'purpose': 'Synthetic access test',
                'expiresAt': int(time.time()) + 600,
                'requesterId': 'attacker-supplied-id',
            },
        ), None))

        self.assertEqual(status, 201)
        item = self.table.put_item.call_args.kwargs['Item']
        self.assertEqual(item['PK'], 'USER#identity-owner')
        self.assertEqual(item['requesterId'], 'requester-1')

    def test_consent_is_bound_to_requester_and_expiry(self):
        request_id = str(uuid.uuid4())
        expires_at = int(time.time()) + 600
        self.table.get_item.return_value = {
            'Item': {
                'PK': 'USER#owner-1',
                'SK': f'REQ#{request_id}',
                'requestId': request_id,
                'requesterId': 'requester-1',
                'requesterName': 'requester@example.test',
                'purpose': 'Synthetic access test',
                'requestedFields': ['name'],
                'requestedDocuments': [],
                'status': 'PENDING',
                'expiresAt': expires_at,
            }
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/access/consent',
            body={
                'requestId': request_id,
                'status': 'APPROVED',
                'approvedFields': {'name': True},
                'approvedDocuments': [],
            },
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['status'], 'APPROVED')
        transaction = self.table.meta.client.transact_write_items.call_args.kwargs['TransactItems']
        consent = transaction[0]['Put']['Item']
        self.assertEqual(consent['PK']['S'], 'USER#owner-1')
        self.assertEqual(consent['SK']['S'], f'CONSENT#requester-1#{request_id}')
        self.assertEqual(consent['expiresAt']['N'], str(expires_at))

    def test_access_history_is_owner_scoped_and_projects_safe_fields(self):
        self.table.query.return_value = {
            'Items': [{
                'PK': 'USER#owner-1',
                'SK': 'LOG#1000#test',
                'requesterName': 'requester@example.test',
                'accessedFields': ['name'],
                'status': 'SUCCESS',
                's3Key': 'vault/private/internal.pdf',
            }]
        }

        status, payload = _response(lambda_function.handler(_event(
            'GET', '/access/history', sub='owner-1',
        ), None))

        self.assertEqual(status, 200)
        query = self.table.query.call_args.kwargs
        self.assertEqual(
            query['ExpressionAttributeValues'],
            {':pk': 'USER#owner-1', ':sk': 'LOG#'},
        )
        self.assertEqual(payload['history'][0]['requesterName'], 'requester@example.test')
        self.assertNotIn('s3Key', payload['history'][0])

    def test_revoked_card_cannot_be_scanned(self):
        self.table.query.return_value = {
            'Items': [{'PK': 'USER#owner-1', 'SK': 'CARD#CARD-ABC123'}]
        }
        self.table.get_item.return_value = {
            'Item': {
                'PK': 'USER#owner-1',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'REVOKED',
            }
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 409)
        self.assertEqual(payload['status'], 'REVOKED')

    def test_unknown_card_is_reported_as_unregistered(self):
        self.table.query.return_value = {'Items': []}

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 404)
        self.assertEqual(payload['status'], 'UNREGISTERED_CARD')

    def test_invalid_uid_is_rejected_before_database_lookup(self):
        status, _ = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'not-an-rfid-reference'},
        ), None))

        self.assertEqual(status, 400)
        self.table.query.assert_not_called()

    def test_uid_normalization_accepts_supported_forms_and_lengths(self):
        values = {
            '63:24:CB:F5': '63:24:CB:F5',
            '63:24:cb:f5': '63:24:CB:F5',
            '63 24 CB F5': '63:24:CB:F5',
            '6324CBF5': '63:24:CB:F5',
            '00112233445566': '00:11:22:33:44:55:66',
            '00112233445566778899': '00:11:22:33:44:55:66:77:88:99',
        }
        for value, expected in values.items():
            with self.subTest(value=value):
                self.assertEqual(lambda_function.normalize_rfid_uid(value), expected)

    def test_uid_normalization_rejects_malformed_and_unsupported_lengths(self):
        for value in ('63::24:CB:F5', '63:2:CB:F5', '63:24-GG-F5', '6324CB', '001122334455'):
            with self.subTest(value=value):
                self.assertIsNone(lambda_function.normalize_rfid_uid(value))

    def test_scan_session_expires_before_any_card_lookup(self):
        session_id = str(uuid.uuid4())
        self.table.get_item.return_value = {
            'Item': {
                'status': 'OPEN',
                'expiresAt': int(time.time()) - 1,
            }
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan',
            body={
                'uid': '63:24:CB:F5',
                'eventId': 'reader-event-0002',
                'sessionId': session_id,
            },
        ), None))

        self.assertEqual(status, 410)
        self.assertEqual(payload['status'], 'EXPIRED_SCAN_SESSION')
        self.table.query.assert_not_called()

    def test_duplicate_scan_event_is_rejected_without_processing(self):
        session_id = str(uuid.uuid4())
        self.table.get_item.side_effect = [
            {'Item': {'status': 'OPEN', 'expiresAt': int(time.time()) + 60}},
            {'Item': {'expiresAt': int(time.time()) + 600}},
        ]
        self.table.meta.client.transact_write_items.side_effect = _ClientError(
            {'Error': {'Code': 'TransactionCanceledException'}},
            'TransactWriteItems',
        )

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan',
            body={
                'uid': '63:24:CB:F5',
                'eventId': 'reader-event-0003',
                'sessionId': session_id,
            },
        ), None))

        self.assertEqual(status, 409)
        self.assertEqual(payload['status'], 'DUPLICATE_EVENT')
        self.table.query.assert_not_called()


    def test_blocked_card_cannot_be_scanned(self):
        self.table.query.return_value = {
            'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]
        }
        self.table.get_item.return_value = {
            'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'BLOCKED',
            }
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 409)
        self.assertEqual(payload['status'], 'BLOCKED')

    def test_private_scan_fields_are_not_returned(self):
        self.table.query.side_effect = [
            {'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]},
            {'Items': []},
            {'Items': []},
        ]
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }},
            {'Item': {'name': 'Synthetic Person', 'digiId': 'DID-TEST'}},
            {'Item': {'fieldPermissions': {}}},
        ]

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 200)
        identity = payload['authorizedIdentity']
        self.assertNotIn('name', identity)
        self.assertNotIn('digiId', identity)

    def test_private_document_is_not_shared_even_when_category_permission_is_public(self):
        document_id = str(uuid.uuid4())
        self.table.query.side_effect = [
            {'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]},
            {'Items': []},
            {'Items': [{
                'id': document_id,
                'title': 'Synthetic private file',
                'category': 'personal',
                'fileName': 'private.pdf',
                's3Key': f'vault/identity-owner/{document_id}.pdf',
                'status': 'UPLOADED',
                'privacy': 'PRIVATE',
            }]},
        ]
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }},
            {'Item': {'name': 'Synthetic Person'}},
            {'Item': {'fieldPermissions': {'personalRecords': 'PUBLIC'}}},
        ]

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['authorizedDocuments'], [])
        self.assertIn('Personal Documents', payload['privateFieldsWithheld'])
        self.s3.generate_presigned_url.assert_not_called()

    def test_private_document_cannot_be_requested_for_consent(self):
        document_id = str(uuid.uuid4())
        expires_at = int(time.time()) + 3600
        self.table.query.return_value = {
            'Items': [{
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }]
        }
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }},
            {'Item': {
                'id': document_id,
                'category': 'personal',
                'privacy': 'PRIVATE',
                'status': 'UPLOADED',
            }},
            {'Item': {'fieldPermissions': {'personalRecords': 'APPROVAL_REQUIRED'}}},
        ]

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/access/request', sub='requester-1',
            body={
                'cardReference': 'RF-11223344',
                'requestedFields': ['name'],
                'requestedDocuments': [document_id],
                'purpose': 'Synthetic consent test',
                'expiresAt': expires_at,
            },
        ), None))

        self.assertEqual(status, 403)
        self.table.put_item.assert_not_called()

    def test_approval_required_field_stays_withheld_without_consent(self):
        self.table.query.side_effect = [
            {'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]},
            {'Items': []},
            {'Items': []},
        ]
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }},
            {'Item': {'name': 'Synthetic Person'}},
            {'Item': {'fieldPermissions': {'name': 'APPROVAL_REQUIRED'}}},
        ]

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 200)
        self.assertNotIn('name', payload['authorizedIdentity'])
        self.assertIn('name', payload['approvalRequiredFields'])

    def test_approved_consent_is_consumed_once_during_scan(self):
        self.table.query.side_effect = [
            {'Items': [{'PK': 'USER#identity-owner', 'SK': 'CARD#CARD-ABC123'}]},
            {'Items': [{
                'PK': 'USER#identity-owner',
                'SK': 'CONSENT#requester-1#request-1',
                'status': 'APPROVED',
                'expiresAt': int(time.time()) + 600,
                'approvedFields': {'name': True},
                'approvedDocuments': [],
            }]},
            {'Items': []},
        ]
        self.table.get_item.side_effect = [
            {'Item': {
                'PK': 'USER#identity-owner',
                'SK': 'CARD#CARD-ABC123',
                'cardReference': 'RF-11223344',
                'status': 'ACTIVE',
            }},
            {'Item': {'name': 'Synthetic Person'}},
            {'Item': {'fieldPermissions': {'name': 'APPROVAL_REQUIRED'}}},
        ]

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/card/scan', sub='requester-1',
            body={'cardReference': 'RF-11223344'},
        ), None))

        self.assertEqual(status, 200)
        self.assertEqual(payload['authorizedIdentity']['name'], 'Synthetic Person')
        self.table.update_item.assert_any_call(
            Key={
                'PK': 'USER#identity-owner',
                'SK': 'CONSENT#requester-1#request-1',
            },
            UpdateExpression='SET #status = :consumed, consumedAt = :consumedAt',
            ConditionExpression='#status = :approved AND expiresAt > :now',
            ExpressionAttributeNames={'#status': 'status'},
            ExpressionAttributeValues=unittest.mock.ANY,
        )
        scan_log = self.table.put_item.call_args.kwargs['Item']
        self.assertTrue(scan_log['SK'].startswith('LOG#'))

    def test_document_download_projection_never_returns_storage_key(self):
        document_id = str(uuid.uuid4())
        self.table.query.return_value = {
            'Items': [{
                'id': document_id,
                'title': 'Synthetic document',
                'category': 'personal',
                'fileName': 'synthetic.pdf',
                'uploadedAt': '2026-01-01T00:00:00Z',
                'fileSizeBytes': 100,
                's3Key': 'vault/owner-1/document.pdf',
            }]
        }

        status, payload = _response(lambda_function.handler(_event('GET', '/documents'), None))

        self.assertEqual(status, 200)
        document = payload['documents'][0]
        self.assertIn('downloadUrl', document)
        self.assertNotIn('s3Key', document)

    def test_document_listing_serializes_dynamodb_decimal_file_size(self):
        document_id = str(uuid.uuid4())
        self.table.query.return_value = {
            'Items': [{
                'id': document_id,
                'title': 'Synthetic document',
                'category': 'personal',
                'fileName': 'synthetic.txt',
                'fileSizeBytes': Decimal('42'),
                'status': 'UPLOADED',
                's3Key': 'vault/owner-1/synthetic.txt',
            }]
        }

        status, payload = _response(lambda_function.handler(
            _event('GET', '/documents'), None,
        ))

        self.assertEqual(status, 200)
        self.assertEqual(payload['documents'][0]['fileSizeBytes'], 42)

    def test_document_upload_format_allowlist_and_size_boundary(self):
        expected = {
            'pdf': 'application/pdf',
            'doc': 'application/msword',
            'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            'xls': 'application/vnd.ms-excel',
            'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            'ppt': 'application/vnd.ms-powerpoint',
            'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
            'txt': 'text/plain',
            'csv': 'text/csv',
            'jpg': 'image/jpeg',
            'jpeg': 'image/jpeg',
            'png': 'image/png',
            'webp': 'image/webp',
            'rtf': 'application/rtf',
            'odt': 'application/vnd.oasis.opendocument.text',
            'ods': 'application/vnd.oasis.opendocument.spreadsheet',
            'odp': 'application/vnd.oasis.opendocument.presentation',
        }
        self.assertEqual(lambda_function.DOCUMENT_MIME_TYPES, expected)
        self.assertEqual(
            lambda_function.MAX_DOCUMENT_SIZE_BYTES,
            25 * 1024 * 1024,
        )
        self.assertEqual(lambda_function.document_mime_type('archive.PDF'), 'application/pdf')
        self.assertIsNone(lambda_function.document_mime_type('script.exe'))

        payload = {
            'title': 'Synthetic file',
            'category': 'personal',
            'fileName': 'synthetic.pdf',
            'fileSizeBytes': lambda_function.MAX_DOCUMENT_SIZE_BYTES,
            'contentType': 'application/pdf',
        }
        status, _ = _response(lambda_function.handler(
            _event('POST', '/documents/upload-url', body=payload), None
        ))
        self.assertEqual(status, 200)

        payload['fileSizeBytes'] += 1
        status, _ = _response(lambda_function.handler(
            _event('POST', '/documents/upload-url', body=payload), None
        ))
        self.assertEqual(status, 400)
        self.assertEqual(self.table.put_item.call_count, 1)

    def test_document_upload_creates_private_pending_metadata_with_conditional_write(self):
        payload = {
            'title': 'Synthetic report',
            'category': 'educational',
            'fileName': 'report.docx',
            'fileSizeBytes': 1024,
            'contentType': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        }

        status, response = _response(lambda_function.handler(
            _event('POST', '/documents/upload-url', body=payload), None
        ))

        self.assertEqual(status, 200)
        self.assertEqual(response['uploadUrl'], 'https://signed.example.test/file')
        item = self.table.put_item.call_args.kwargs['Item']
        self.assertEqual(item['ownerSub'], 'owner-1')
        self.assertEqual(item['mimeType'], payload['contentType'])
        self.assertEqual(item['privacy'], 'PRIVATE')
        self.assertEqual(item['status'], 'PENDING')
        self.assertNotIn('uploadedAt', item)
        self.table.put_item.assert_called_once_with(
            Item=item,
            ConditionExpression='attribute_not_exists(PK) AND attribute_not_exists(SK)',
        )
        self.s3.generate_presigned_url.assert_called_once_with(
            'put_object',
            Params={
                'Bucket': lambda_function.BUCKET_NAME,
                'Key': item['s3Key'],
                'ContentType': payload['contentType'],
                'ContentLength': payload['fileSizeBytes'],
            },
            ExpiresIn=lambda_function.DOCUMENT_UPLOAD_URL_TTL_SECONDS,
        )

    def test_document_upload_rejects_mime_mismatch_and_unsupported_extension(self):
        base = {
            'title': 'Synthetic file',
            'category': 'personal',
            'fileName': 'synthetic.pdf',
            'fileSizeBytes': 100,
            'contentType': 'image/png',
        }
        status, _ = _response(lambda_function.handler(
            _event('POST', '/documents/upload-url', body=base), None
        ))
        self.assertEqual(status, 400)
        self.table.put_item.assert_not_called()

        base.update({'fileName': 'payload.exe', 'contentType': 'application/octet-stream'})
        status, _ = _response(lambda_function.handler(
            _event('POST', '/documents/upload-url', body=base), None
        ))
        self.assertEqual(status, 400)
        self.table.put_item.assert_not_called()

    def test_document_upload_duplicate_identifier_does_not_overwrite_metadata(self):
        document_id = uuid.uuid4()
        self.table.put_item.side_effect = _ClientError(
            {'Error': {'Code': 'ConditionalCheckFailedException'}},
            'PutItem',
        )
        payload = {
            'title': 'Synthetic file',
            'category': 'personal',
            'fileName': 'synthetic.txt',
            'fileSizeBytes': 10,
            'contentType': 'text/plain',
        }

        with patch.object(lambda_function.uuid, 'uuid4', return_value=document_id):
            status, _ = _response(lambda_function.handler(_event(
                'POST', '/documents/upload-url', body=payload,
            ), None))

        self.assertEqual(status, 409)
        self.table.put_item.assert_called_once()
        self.assertEqual(
            self.table.put_item.call_args.kwargs['ConditionExpression'],
            'attribute_not_exists(PK) AND attribute_not_exists(SK)',
        )

    def test_document_listing_hides_pending_uploads(self):
        uploaded_id = str(uuid.uuid4())
        pending_id = str(uuid.uuid4())
        self.table.query.return_value = {'Items': [
            {
                'id': uploaded_id,
                'title': 'Ready',
                'fileName': 'ready.pdf',
                's3Key': f'vault/owner-1/{uploaded_id}.pdf',
                'status': 'UPLOADED',
            },
            {
                'id': pending_id,
                'title': 'Incomplete',
                'fileName': 'incomplete.pdf',
                's3Key': f'vault/owner-1/{pending_id}.pdf',
                'status': 'PENDING',
            },
        ]}

        status, response = _response(lambda_function.handler(_event('GET', '/documents'), None))

        self.assertEqual(status, 200)
        self.assertEqual([doc['id'] for doc in response['documents']], [uploaded_id])
        self.s3.generate_presigned_url.assert_called_once()

    def test_document_listing_cleans_up_stale_pending_uploads(self):
        document_id = str(uuid.uuid4())
        document = {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            's3Key': f'vault/owner-1/{document_id}.pdf',
            'status': 'PENDING',
            'uploadStartedAt': int(time.time()) - 3601,
        }
        self.table.query.return_value = {'Items': [document]}

        status, response = _response(lambda_function.handler(_event('GET', '/documents'), None))

        self.assertEqual(status, 200)
        self.assertEqual(response['documents'], [])
        self.s3.delete_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
        )
        self.table.update_item.assert_called_once()
        self.table.delete_item.assert_called_once()

    def test_document_completion_verifies_s3_before_marking_metadata_uploaded(self):
        document_id = str(uuid.uuid4())
        document = {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            'fileName': 'synthetic.pdf',
            'mimeType': 'application/pdf',
            'privacy': 'PRIVATE',
            'fileSizeBytes': 100,
            's3Key': f'vault/owner-1/{document_id}.pdf',
            'status': 'PENDING',
        }
        self.table.get_item.return_value = {'Item': document}
        self.s3.head_object.return_value = {
            'ContentLength': 100,
            'ContentType': 'application/pdf',
        }
        self.s3.get_object.return_value = {'Body': io.BytesIO(b'%PDF-1.7 synthetic test data')}

        status, response = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 200)
        self.assertTrue(response['uploaded'])
        self.s3.head_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
        )
        self.table.update_item.assert_called_once()
        self.assertIn('uploadedAt', self.table.update_item.call_args.kwargs['UpdateExpression'])
        self.assertEqual(
            self.table.update_item.call_args.kwargs['ConditionExpression'],
            '#status = :pending AND ownerSub = :ownerSub',
        )
        self.s3.get_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
            Range='bytes=0-1023',
        )

    def test_document_completion_serializes_dynamodb_decimal_file_size(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {'Item': {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            'fileName': 'synthetic.txt',
            'mimeType': 'text/plain',
            'privacy': 'PRIVATE',
            'fileSizeBytes': Decimal('42'),
            's3Key': f'vault/owner-1/{document_id}.txt',
            'status': 'PENDING',
        }}
        self.s3.head_object.return_value = {
            'ContentLength': 42,
            'ContentType': 'text/plain',
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 200)
        self.assertTrue(payload['uploaded'])
        self.assertEqual(payload['document']['fileSizeBytes'], 42)

    def test_document_completion_is_idempotent_for_an_already_uploaded_file(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {'Item': {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            'fileName': 'synthetic.txt',
            'mimeType': 'text/plain',
            'privacy': 'PRIVATE',
            'fileSizeBytes': 10,
            'status': 'UPLOADED',
            'uploadedAt': '2026-01-01T00:00:00Z',
        }}

        status, response = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 200)
        self.assertTrue(response['uploaded'])
        self.s3.head_object.assert_not_called()
        self.table.update_item.assert_not_called()

    def test_document_completion_is_owner_scoped(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', sub='not-owner',
            body={'id': document_id},
        ), None))

        self.assertEqual(status, 404)
        self.s3.head_object.assert_not_called()
        self.table.update_item.assert_not_called()

    def test_document_completion_rejects_mismatched_file_signature_and_cleans_object(self):
        document_id = str(uuid.uuid4())
        document = {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            'fileName': 'synthetic.pdf',
            'mimeType': 'application/pdf',
            'fileSizeBytes': 100,
            's3Key': f'vault/owner-1/{document_id}.pdf',
            'status': 'PENDING',
        }
        self.table.get_item.return_value = {'Item': document}
        self.s3.head_object.return_value = {
            'ContentLength': 100,
            'ContentType': 'application/pdf',
        }
        self.s3.get_object.return_value = {'Body': io.BytesIO(b'<html>not a PDF</html>')}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 400)
        self.s3.delete_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
        )
        self.table.update_item.assert_called_once()
        self.table.delete_item.assert_called_once()

    def test_document_completion_cleans_up_object_when_uploaded_metadata_does_not_match(self):
        document_id = str(uuid.uuid4())
        document = {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'id': document_id,
            'ownerSub': 'owner-1',
            'fileName': 'synthetic.pdf',
            'mimeType': 'application/pdf',
            'fileSizeBytes': 100,
            's3Key': f'vault/owner-1/{document_id}.pdf',
            'status': 'PENDING',
        }
        self.table.get_item.return_value = {'Item': document}
        self.s3.head_object.return_value = {
            'ContentLength': 99,
            'ContentType': 'application/pdf',
        }

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/documents/complete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 409)
        self.s3.delete_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
        )
        self.table.delete_item.assert_called_once()

    def test_cancel_upload_removes_only_the_authenticated_owners_pending_object(self):
        document_id = str(uuid.uuid4())
        document = {
            'PK': 'USER#owner-1',
            'SK': f'DOC#{document_id}',
            'ownerSub': 'owner-1',
            's3Key': f'vault/owner-1/{document_id}.pdf',
            'status': 'PENDING',
        }
        self.table.get_item.return_value = {'Item': document}

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/documents/cancel-upload', body={'id': document_id},
        ), None))

        self.assertEqual(status, 200)
        self.assertTrue(payload['cancelled'])
        self.s3.delete_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=document['s3Key'],
        )
        self.table.delete_item.assert_called_once()

    def test_upload_cancellation_rejects_another_owners_document(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/documents/cancel-upload', sub='not-owner',
            body={'id': document_id},
        ), None))

        self.assertEqual(status, 404)
        self.s3.delete_object.assert_not_called()
        self.table.update_item.assert_not_called()

    def test_document_deletion_requires_owner_record(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {}

        status, _ = _response(lambda_function.handler(_event(
            'POST', '/documents/delete', sub='not-owner',
            body={'id': document_id},
        ), None))

        self.assertEqual(status, 404)
        self.s3.delete_object.assert_not_called()
        self.table.delete_item.assert_not_called()

    def test_owner_document_deletion_removes_metadata_and_s3_object(self):
        document_id = str(uuid.uuid4())
        self.table.get_item.return_value = {
            'Item': {
                'PK': 'USER#owner-1',
                'SK': f'DOC#{document_id}',
                's3Key': f'vault/owner-1/{document_id}_synthetic.pdf',
            }
        }

        status, payload = _response(lambda_function.handler(_event(
            'POST', '/documents/delete', body={'id': document_id},
        ), None))

        self.assertEqual(status, 200)
        self.assertTrue(payload['deleted'])
        self.s3.delete_object.assert_called_once_with(
            Bucket=lambda_function.BUCKET_NAME,
            Key=f'vault/owner-1/{document_id}_synthetic.pdf',
        )
        self.table.delete_item.assert_called_once_with(
            Key={'PK': 'USER#owner-1', 'SK': f'DOC#{document_id}'},
        )


if __name__ == '__main__':
    unittest.main()

import json
import logging
import os
import re
import time
import uuid
from decimal import Decimal
from urllib.parse import quote
import boto3
from boto3.dynamodb.types import TypeSerializer
from botocore.exceptions import ClientError

dynamodb = boto3.resource('dynamodb', region_name=os.environ.get('AWS_REGION', 'ap-southeast-2'))
s3 = boto3.client('s3', region_name=os.environ.get('AWS_REGION', 'ap-southeast-2'))

TABLE_NAME = os.environ.get('TABLE_NAME', 'digiid-data')
BUCKET_NAME = os.environ.get('BUCKET_NAME', 'digiid-vault-721449415246-aps2')
table = dynamodb.Table(TABLE_NAME)

DEFAULT_PERMISSIONS = {
    'name': 'PRIVATE',
    'digiId': 'PRIVATE',
    'photo': 'PRIVATE',
    'bloodGroup': 'PRIVATE',
    'phone': 'PRIVATE',
    'dateOfBirth': 'PRIVATE',
    'medicalRecords': 'PRIVATE',
    'identityDocuments': 'PRIVATE',
    'educationalRecords': 'PRIVATE',
    'personalRecords': 'PRIVATE',
    'otherRecords': 'PRIVATE',
    'email': 'PRIVATE'
}
PERMISSION_VALUES = {'PUBLIC', 'APPROVAL_REQUIRED', 'PRIVATE'}
PROFILE_FIELDS = {'name', 'bloodGroup', 'dateOfBirth', 'phone'}
FIELD_NAMES = set(DEFAULT_PERMISSIONS)
DOCUMENT_CATEGORIES = {'personal', 'educational', 'medical', 'identity', 'other'}
DOCUMENT_MIME_TYPES = {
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
    'odp': 'application/vnd.oasis.opendocument.presentation'
}
MAX_DOCUMENT_SIZE_BYTES = 25 * 1024 * 1024
DOCUMENT_UPLOAD_URL_TTL_SECONDS = 900
DOCUMENT_DOWNLOAD_URL_TTL_SECONDS = 900
logger = logging.getLogger(__name__)
logger.setLevel(logging.INFO)
ddb_serializer = TypeSerializer()

def serialize_ddb_map(values):
    return {key: ddb_serializer.serialize(value) for key, value in values.items()}


def json_default(value):
    if isinstance(value, Decimal):
        if value == value.to_integral_value():
            return int(value)
        return float(value)
    raise TypeError(f'Object of type {type(value).__name__} is not JSON serializable')


def build_response(status_code, body):
    return {
        'statusCode': status_code,
        'headers': {
            'Content-Type': 'application/json',
            'Access-Control-Allow-Origin': os.environ.get('ALLOWED_WEB_ORIGIN', 'https://d3uy3l5u43jp.cloudfront.net'),
            'Access-Control-Allow-Headers': 'Content-Type,Authorization',
            'Access-Control-Allow-Methods': 'GET,POST,PUT,DELETE,OPTIONS',
            'Vary': 'Origin'
        },
        'body': json.dumps(body, default=json_default)
    }

def get_user_id(event):
    # API Gateway's JWT authorizer verifies the signature, issuer, audience,
    # and expiration. Only its request-context claims are trusted here.
    claims = event.get('requestContext', {}).get('authorizer', {}).get('jwt', {}).get('claims', {})
    sub = claims.get('sub')
    token_use = claims.get('token_use')
    if (isinstance(sub, str) and 1 <= len(sub) <= 128 and
            not any(ord(char) < 32 for char in sub) and
            token_use in ('id', 'access')):
        verified_email = (
            claims.get('email', '')
            if str(claims.get('email_verified', '')).lower() == 'true'
            else ''
        )
        return sub, verified_email
    return None, None


def parse_body(event):
    raw_body = event.get('body') or '{}'
    if not isinstance(raw_body, str) or len(raw_body) > 100_000:
        return None
    try:
        body = json.loads(raw_body)
    except (TypeError, ValueError):
        return None
    return body if isinstance(body, dict) else None


def public_document(item, download_url=None):
    fields = ('id', 'title', 'category', 'fileName', 'uploadedAt', 'fileSizeBytes')
    result = {field: item[field] for field in fields if field in item}
    file_name = item.get('fileName')
    mime_type = item.get('mimeType')
    if not isinstance(mime_type, str):
        mime_type = document_mime_type(file_name) if isinstance(file_name, str) else None
    result['mimeType'] = mime_type or 'application/octet-stream'
    result['privacy'] = item.get('privacy', 'PRIVATE')
    if download_url:
        result['downloadUrl'] = download_url
    return result


def document_mime_type(file_name):
    extension = os.path.splitext(file_name)[1][1:].lower()
    return DOCUMENT_MIME_TYPES.get(extension)


def document_content_matches(file_name, prefix):
    extension = os.path.splitext(file_name)[1][1:].lower()
    if extension == 'pdf':
        return b'%PDF-' in prefix[:1024]
    if extension in ('jpg', 'jpeg'):
        return prefix.startswith(b'\xff\xd8\xff')
    if extension == 'png':
        return prefix.startswith(b'\x89PNG\r\n\x1a\n')
    if extension == 'webp':
        return len(prefix) >= 12 and prefix[:4] == b'RIFF' and prefix[8:12] == b'WEBP'
    if extension in ('doc', 'xls', 'ppt'):
        return prefix.startswith(b'\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1')
    if extension in ('docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp'):
        return prefix.startswith(b'PK\x03\x04')
    if extension == 'rtf':
        return prefix.lstrip(b'\xef\xbb\xbf \t\r\n').startswith(b'{\\rtf')
    return True


def valid_document_file_name(file_name):
    return (
        isinstance(file_name, str) and
        1 <= len(file_name) <= 255 and
        file_name not in ('.', '..') and
        '/' not in file_name and
        '\\' not in file_name and
        not any(ord(char) < 32 or ord(char) == 127 for char in file_name)
    )


def valid_document_id(document_id):
    try:
        uuid.UUID(document_id)
        return True
    except (ValueError, TypeError, AttributeError):
        return False


def document_download_url(doc):
    file_name = doc.get('fileName', 'document')
    mime_type = doc.get('mimeType') or document_mime_type(file_name) or 'application/octet-stream'
    disposition = 'inline' if mime_type in {
        'application/pdf', 'image/jpeg', 'image/png', 'image/webp'
    } else 'attachment'
    safe_name = quote(file_name, safe='')
    return s3.generate_presigned_url(
        'get_object',
        Params={
            'Bucket': BUCKET_NAME,
            'Key': doc['s3Key'],
            'ResponseContentType': mime_type,
            'ResponseContentDisposition': f"{disposition}; filename*=UTF-8''{safe_name}"
        },
        ExpiresIn=DOCUMENT_DOWNLOAD_URL_TTL_SECONDS
    )


def cancel_pending_document_upload(user_id, doc_id, doc):
    key = {'PK': f'USER#{user_id}', 'SK': f'DOC#{doc_id}'}
    if doc.get('status') == 'UPLOADED':
        return False
    if doc.get('status') == 'PENDING':
        try:
            table.update_item(
                Key=key,
                UpdateExpression='SET #status = :cancelled',
                ConditionExpression='#status = :pending AND ownerSub = :ownerSub',
                ExpressionAttributeNames={'#status': 'status'},
                ExpressionAttributeValues={
                    ':pending': 'PENDING',
                    ':cancelled': 'CANCELLED',
                    ':ownerSub': user_id
                }
            )
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') != 'ConditionalCheckFailedException':
                raise
            current = table.get_item(Key=key, ConsistentRead=True).get('Item')
            if not current or current.get('status') == 'UPLOADED':
                return False
            if current.get('status') != 'CANCELLED':
                return False
            doc = current
    elif doc.get('status') != 'CANCELLED':
        return False

    s3_key = doc.get('s3Key')
    if not isinstance(s3_key, str) or not s3_key.startswith(f'vault/{user_id}/'):
        raise ValueError('Document storage metadata is invalid')
    s3.delete_object(Bucket=BUCKET_NAME, Key=s3_key)
    table.delete_item(
        Key=key,
        ConditionExpression='#status = :cancelled AND ownerSub = :ownerSub',
        ExpressionAttributeNames={'#status': 'status'},
        ExpressionAttributeValues={':cancelled': 'CANCELLED', ':ownerSub': user_id}
    )
    return True


def public_card(item):
    fields = (
        'cardId', 'cardUid', 'cardReference', 'status', 'label', 'version',
        'syncStatus', 'physicalVerificationStatus', 'registeredAt', 'linkedAt',
        'physicalVerifiedAt', 'revokedAt'
    )
    return {field: item[field] for field in fields if field in item}


def public_profile(item):
    fields = ('sub', 'email', 'name', 'digiId', 'bloodGroup', 'dateOfBirth',
              'phone', 'isCardLinked', 'updatedAt')
    return {field: item[field] for field in fields if field in item}


def is_valid_card_reference(value):
    return isinstance(value, str) and re.fullmatch(
        r'RF-(?:[A-F0-9]{8}|[A-F0-9]{14}|[A-F0-9]{20})',
        value.upper()
    ) is not None


def normalize_rfid_uid(value):
    if not isinstance(value, str):
        return None
    value = value.strip()
    if ':' in value or ' ' in value:
        if ':' in value and ' ' in value:
            return None
        separator = ':' if ':' in value else ' '
        parts = value.split(separator)
        if any(re.fullmatch(r'[A-Fa-f0-9]{2}', part) is None for part in parts):
            return None
    else:
        if re.fullmatch(r'(?:[A-Fa-f0-9]{8}|[A-Fa-f0-9]{14}|[A-Fa-f0-9]{20})', value) is None:
            return None
        parts = [value[index:index + 2] for index in range(0, len(value), 2)]
    if len(parts) not in (4, 7, 10):
        return None
    return ':'.join(part.upper() for part in parts)


def uid_from_card_reference(value):
    if not is_valid_card_reference(value):
        return None
    return normalize_rfid_uid(value[3:])


def scan_session_key(user_id, session_id):
    return {'PK': f'USER#{user_id}', 'SK': f'SCAN#{session_id}'}


def consent_expiry(value):
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    now = int(time.time())
    if value <= now or value > now + 24 * 60 * 60:
        return None
    return value


def load_card_by_reference(card_ref, active_only=False):
    values = {':gpk': f'CARD#{card_ref}'}
    key_condition = 'GSI1PK = :gpk'
    if active_only:
        key_condition += ' AND GSI1SK = :active'
        values[':active'] = 'ACTIVE'
    matches = table.query(
        IndexName='GSI1',
        KeyConditionExpression=key_condition,
        ExpressionAttributeValues=values
    ).get('Items', [])
    for match in matches:
        if not match.get('PK') or not match.get('SK'):
            continue
        current = table.get_item(
            Key={'PK': match['PK'], 'SK': match['SK']},
            ConsistentRead=True
        ).get('Item')
        if current and current.get('cardReference') == card_ref:
            if not active_only or current.get('status') == 'ACTIVE':
                return current
    return None

def handler(event, context):
    method = event.get('requestContext', {}).get('http', {}).get('method', '')
    path = event.get('requestContext', {}).get('http', {}).get('path', '')
    logger.info(json.dumps({
        'event': 'api_request',
        'requestId': event.get('requestContext', {}).get('requestId', ''),
        'method': method,
        'path': path
    }))

    if method == 'OPTIONS':
        return build_response(200, {'message': 'OK'})

    # API Gateway's Cognito JWT authorizer must inject these claims. Never use
    # client-controlled headers or request fields as evidence of identity.
    user_id, email = get_user_id(event)
    if not user_id:
        return build_response(401, {'error': 'Unauthorized: verified Cognito identity required'})
    body = parse_body(event)
    if method in ('POST', 'PUT', 'PATCH') and body is None:
        return build_response(400, {'error': 'Request body must be a valid JSON object under 100 KB'})

    # -------------------------------------------------------------
    # 1. CORE SCAN & RETRIEVAL WORKFLOW (MOBILE / SCANNER CLIENT)
    # -------------------------------------------------------------
    # POST /card/scan - A UID is a lookup value; the JWT remains the identity.
    if path == '/card/scan' and method == 'POST':
        card_uid = normalize_rfid_uid(body.get('uid'))
        if card_uid:
            card_ref = f"RF-{card_uid.replace(':', '')}"
        else:
            card_ref = body.get('cardReference')
            card_uid = uid_from_card_reference(card_ref)
            if not card_uid:
                return build_response(400, {'error': 'A valid 4-byte, 7-byte, or 10-byte RFID UID is required'})

        session_id = body.get('sessionId')
        event_id = body.get('eventId')
        if 'uid' in body and (
                not isinstance(session_id, str) or
                re.fullmatch(r'[A-Fa-f0-9-]{36}', session_id) is None or
                not isinstance(event_id, str) or
                re.fullmatch(r'[A-Za-z0-9_-]{8,80}', event_id) is None):
            return build_response(400, {'error': 'A valid scan session and eventId are required'})

        scan_key = None
        if session_id:
            scan_key = scan_session_key(user_id, session_id)
            scan_session = table.get_item(Key=scan_key, ConsistentRead=True).get('Item')
            now = int(time.time())
            if not scan_session or scan_session.get('expiresAt', 0) <= now:
                return build_response(410, {
                    'status': 'EXPIRED_SCAN_SESSION',
                    'message': 'The scan session expired. Start a new scan.'
                })
            if scan_session.get('status') != 'OPEN':
                return build_response(409, {
                    'status': 'SCAN_SESSION_USED',
                    'message': 'This scan session has already been processed.'
                })
            event_key = {'PK': f'USER#{user_id}', 'SK': f'RFID_EVENT#{event_id}'}
            try:
                table.meta.client.transact_write_items(TransactItems=[
                    {
                        'Put': {
                            'TableName': TABLE_NAME,
                            'Item': serialize_ddb_map({
                                **event_key,
                                'eventId': event_id,
                                'createdAt': now,
                                'expiresAt': now + 600,
                            }),
                            'ConditionExpression': 'attribute_not_exists(PK) OR expiresAt <= :now',
                            'ExpressionAttributeValues': {':now': {'N': str(now)}},
                        }
                    },
                    {
                        'Update': {
                            'TableName': TABLE_NAME,
                            'Key': serialize_ddb_map(scan_key),
                            'UpdateExpression': 'SET #status = :consumed, consumedAt = :now, eventId = :eventId',
                            'ConditionExpression': '#status = :open AND expiresAt > :now',
                            'ExpressionAttributeNames': {'#status': 'status'},
                            'ExpressionAttributeValues': {
                                ':open': {'S': 'OPEN'},
                                ':consumed': {'S': 'CONSUMED'},
                                ':now': {'N': str(now)},
                                ':eventId': {'S': event_id},
                            },
                        }
                    },
                ])
            except ClientError as exc:
                if exc.response.get('Error', {}).get('Code') != 'TransactionCanceledException':
                    raise
                prior_event = table.get_item(
                    Key=event_key, ConsistentRead=True
                ).get('Item')
                if prior_event and prior_event.get('expiresAt', 0) > now:
                    return build_response(409, {
                        'status': 'DUPLICATE_EVENT',
                        'message': 'This RFID scan event was already processed.'
                    })
                return build_response(409, {
                    'status': 'SCAN_SESSION_USED',
                    'message': 'This scan session expired or was already processed.'
                })

        def finish_scan_session(result_status):
            if scan_key:
                table.update_item(
                    Key=scan_key,
                    UpdateExpression='SET #status = :complete, resultStatus = :resultStatus, completedAt = :completedAt',
                    ExpressionAttributeNames={'#status': 'status'},
                    ExpressionAttributeValues={
                        ':complete': 'COMPLETE',
                        ':resultStatus': result_status,
                        ':completedAt': int(time.time()),
                    }
                )

        requester_id = user_id
        requester_name = email or 'Verified DIGIID user'

        # Query every state for this reference. Querying only ACTIVE would
        # incorrectly classify revoked or pending cards as unknown.
        card = load_card_by_reference(card_ref)
        if not card:
            finish_scan_session('UNREGISTERED_CARD')
            return build_response(404, {'status': 'UNREGISTERED_CARD', 'message': 'This card is not registered with DIGIID.'})

        card_status = card.get('status', 'PENDING_REGISTRATION')
        if card_status != 'ACTIVE':
            if (card_status == 'PENDING_REGISTRATION' and
                    card.get('PK') == f'USER#{user_id}' and
                    card.get('cardUid', card_uid) == card_uid and scan_key):
                verified_at = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
                table.update_item(
                    Key={'PK': card['PK'], 'SK': card['SK']},
                    UpdateExpression='SET #status = :verified, GSI1SK = :verified, physicalVerificationStatus = :physicalVerified, physicalVerifiedAt = :verifiedAt, physicalVerificationEventId = :eventId',
                    ConditionExpression='#status = :pending AND cardUid = :cardUid',
                    ExpressionAttributeNames={'#status': 'status'},
                    ExpressionAttributeValues={
                        ':pending': 'PENDING_REGISTRATION',
                        ':verified': 'VERIFIED',
                        ':physicalVerified': 'VERIFIED',
                        ':verifiedAt': verified_at,
                        ':eventId': event_id,
                        ':cardUid': card_uid,
                    }
                )
                finish_scan_session('VERIFIED')
                return build_response(200, {
                    'status': 'VERIFIED',
                    'cardId': card.get('cardId'),
                    'cardUid': card_uid,
                    'physicalVerificationStatus': 'VERIFIED',
                    'message': 'Physical card scan verified. Activate the card from card management.'
                })
            finish_scan_session(card_status)
            return build_response(409, {
                'status': card_status if card_status in ('PENDING_REGISTRATION', 'INACTIVE', 'REVOKED', 'BLOCKED', 'REQUIRES_SYNC') else 'INACTIVE',
                'message': 'This card is not available for identity retrieval.'
            })
        user_pk = card.get('PK')
        if not isinstance(user_pk, str) or not user_pk.startswith('USER#'):
            finish_scan_session('INVALID_CARD_RECORD')
            return build_response(403, {'error': 'Card ownership record is invalid'})

        # Fetch Owner Profile
        prof_resp = table.get_item(Key={'PK': user_pk, 'SK': 'PROFILE'})
        profile = prof_resp.get('Item', {})

        # Fetch Owner Permission Settings
        perm_resp = table.get_item(Key={'PK': user_pk, 'SK': 'PERMISSIONS'})
        perms = {**DEFAULT_PERMISSIONS, **perm_resp.get('Item', {}).get('fieldPermissions', {})}

        # Fetch Active Consents for this requester
        consent_resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': user_pk, ':sk': f"CONSENT#{requester_id}#"}
        )
        approved_by_consent = {}
        approved_documents = set()
        for c in consent_resp.get('Items', []):
            if c.get('status') != 'APPROVED' or c.get('expiresAt', 0) <= int(time.time()):
                continue
            try:
                table.update_item(
                    Key={'PK': user_pk, 'SK': c['SK']},
                    UpdateExpression='SET #status = :consumed, consumedAt = :consumedAt',
                    ConditionExpression='#status = :approved AND expiresAt > :now',
                    ExpressionAttributeNames={'#status': 'status'},
                    ExpressionAttributeValues={
                        ':approved': 'APPROVED',
                        ':consumed': 'CONSUMED',
                        ':consumedAt': int(time.time()),
                        ':now': int(time.time())
                    }
                )
            except ClientError as exc:
                if exc.response.get('Error', {}).get('Code') == 'ConditionalCheckFailedException':
                    continue
                raise
            approved_by_consent.update(c.get('approvedFields', {}))
            approved_documents.update(c.get('approvedDocuments', []))

        # Evaluate what fields are accessible
        accessible_data = {
            'cardReference': card_ref,
            'cardLabel': card.get('label'),
            'cardVersion': card.get('version', 1),
            'syncStatus': card.get('syncStatus', 'UNKNOWN'),
            'status': card.get('status')
        }
        approval_required_fields = []
        restricted_fields = []

        all_fields = {
            'digiId': profile.get('digiId'),
            'name': profile.get('name'),
            'bloodGroup': profile.get('bloodGroup'),
            'dateOfBirth': profile.get('dateOfBirth'),
            'phone': profile.get('phone'),
            'email': profile.get('email')
        }

        for field_name, value in all_fields.items():
            perm = perms.get(field_name, 'PRIVATE')
            if perm == 'PUBLIC' and value is not None:
                accessible_data[field_name] = value
            elif perm == 'APPROVAL_REQUIRED':
                # Check if prior consent exists
                if approved_by_consent.get(field_name) is True and value is not None:
                    accessible_data[field_name] = value
                else:
                    approval_required_fields.append(field_name)
            else: # PRIVATE
                restricted_fields.append(field_name)

        # Retrieve documents according to permissions
        doc_resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': user_pk, ':sk': 'DOC#'}
        )
        docs = doc_resp.get('Items', [])
        accessible_documents = []

        for doc in docs:
            if doc.get('status', 'UPLOADED') != 'UPLOADED':
                continue
            category = doc.get('category', 'other')
            perm_key = {
                'identity': 'identityDocuments',
                'educational': 'educationalRecords',
                'medical': 'medicalRecords',
            }.get(category, f'{category}Records')
            category_permission = perms.get(perm_key, 'PRIVATE')
            document_permission = doc.get('privacy', 'PRIVATE')
            if not isinstance(category_permission, str) or category_permission not in PERMISSION_VALUES:
                category_permission = 'PRIVATE'
            if not isinstance(document_permission, str) or document_permission not in PERMISSION_VALUES:
                document_permission = 'PRIVATE'

            can_access = (
                category_permission == 'PUBLIC' and
                document_permission == 'PUBLIC'
            )
            approval_required = (
                category_permission == 'APPROVAL_REQUIRED' or
                document_permission == 'APPROVAL_REQUIRED'
            )
            if category_permission == 'PRIVATE' or document_permission == 'PRIVATE':
                restricted_fields.append(f"{category.capitalize()} Documents")
                continue
            if (not can_access and approval_required and
                    doc.get('id') in approved_documents and
                    (category_permission != 'APPROVAL_REQUIRED' or
                     approved_by_consent.get(perm_key) is True)):
                can_access = True

            expected_prefix = f"vault/{user_pk[5:]}/"
            if (can_access and isinstance(doc.get('s3Key'), str) and
                    doc['s3Key'].startswith(expected_prefix)):
                # Never return database keys or an S3 key to a scanning client.
                download_url = document_download_url(doc)
                accessible_documents.append(public_document(doc, download_url))
            elif approval_required:
                approval_required_fields.append(f"{category.capitalize()} Documents ({doc.get('title')})")
            else:
                restricted_fields.append(f"{category.capitalize()} Documents")

        # Log scan access event in Audit History
        scan_log = {
            'PK': user_pk,
            'SK': f"LOG#{int(time.time()*1000)}#{uuid.uuid4()}",
            'cardReference': card_ref,
            'requesterId': requester_id,
            'requesterName': requester_name,
            'accessedFields': [
                key for key in accessible_data
                if key not in ('cardReference', 'cardLabel', 'cardVersion', 'syncStatus', 'status')
            ],
            'accessedDocuments': [doc['id'] for doc in accessible_documents],
            'timestamp': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'status': 'SUCCESS'
        }
        table.put_item(Item=scan_log)

        finish_scan_session('ACTIVE' if not approval_required_fields else 'APPROVAL_REQUIRED')
        return build_response(200, {
            'status': 'APPROVAL_REQUIRED' if approval_required_fields else 'ACTIVE',
            'authorizedIdentity': accessible_data,
            'authorizedDocuments': accessible_documents,
            'approvalRequiredFields': list(set(approval_required_fields)),
            'privateFieldsWithheld': list(set(restricted_fields)),
            'scanTimestamp': scan_log['timestamp']
        })

    # -------------------------------------------------------------
    # 2. ESP32 HARDWARE SYNC & VERIFICATION API
    # -------------------------------------------------------------
    # GET /hardware/card-status?ref=...
    if path == '/hardware/card-status' and method == 'GET':
        query_params = event.get('queryStringParameters', {}) or {}
        card_ref = query_params.get('ref')
        if not is_valid_card_reference(card_ref):
            return build_response(400, {'error': 'ref query parameter is required'})
        card_ref = card_ref.upper()

        card = load_card_by_reference(card_ref, active_only=True)
        if not card:
            return build_response(404, {'status': 'NOT_REGISTERED_OR_REVOKED'})
        if card.get('PK') != f'USER#{user_id}':
            return build_response(404, {'status': 'NOT_REGISTERED_OR_REVOKED'})
        return build_response(200, {
            'cardReference': card_ref,
            'status': card.get('status'),
            'version': card.get('version', 1),
            'syncStatus': card.get('syncStatus', 'UNKNOWN'),
            'lastVerified': card.get('lastVerified', time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        })

    # POST /hardware/card-sync is intentionally disabled.
    if path == '/hardware/card-sync' and method == 'POST':
        return build_response(410, {
            'error': 'Hardware cloud synchronization is disabled; the phone mediates AWS access.'
        })

    # -------------------------------------------------------------
    # 3. CITIZEN / WEB MANAGEMENT & AUTHENTICATED ENDPOINTS
    # -------------------------------------------------------------
    pk = f"USER#{user_id}"

    # Route: GET /permissions
    if path == '/permissions' and method == 'GET':
        resp = table.get_item(Key={'PK': pk, 'SK': 'PERMISSIONS'})
        item = resp.get('Item', {})
        return build_response(200, {
            'fieldPermissions': {**DEFAULT_PERMISSIONS, **item.get('fieldPermissions', {})},
            **({'updatedAt': item['updatedAt']} if 'updatedAt' in item else {})
        })

    # Route: PUT /permissions (Website data permissions control)
    if path == '/permissions' and (method == 'PUT' or method == 'POST'):
        field_perms = body.get('fieldPermissions')
        if not isinstance(field_perms, dict) or not field_perms:
            return build_response(400, {'error': 'fieldPermissions must be a non-empty object'})
        if any(key not in FIELD_NAMES or not isinstance(value, str) or value not in PERMISSION_VALUES
               for key, value in field_perms.items()):
            return build_response(400, {'error': 'Unknown permission field or invalid permission value'})
        stored = table.get_item(Key={'PK': pk, 'SK': 'PERMISSIONS'}).get('Item', {})
        field_perms = {**DEFAULT_PERMISSIONS, **stored.get('fieldPermissions', {}), **field_perms}
        table.put_item(Item={
            'PK': pk,
            'SK': 'PERMISSIONS',
            'fieldPermissions': field_perms,
            'updatedAt': int(time.time())
        })
        return build_response(200, {'message': 'Permissions updated', 'fieldPermissions': field_perms})

    # Route: GET /profile
    if path == '/profile' and method == 'GET':
        resp = table.get_item(Key={'PK': pk, 'SK': 'PROFILE'})
        return build_response(200, public_profile(resp.get('Item', {})))

    # Route: PUT /profile
    if path == '/profile' and (method == 'PUT' or method == 'POST'):
        updates = {key: value for key, value in body.items() if key in PROFILE_FIELDS}
        if set(body) != set(updates) or not updates:
            return build_response(400, {'error': 'Provide one or more supported profile fields'})
        if any(not isinstance(value, str) or not value.strip() or len(value) > 200
               for value in updates.values()):
            return build_response(400, {'error': 'Profile values must be non-empty strings under 200 characters'})
        names = {f'#{key}': key for key in updates}
        values = {f':{key}': value.strip() for key, value in updates.items()}
        values[':updatedAt'] = int(time.time())
        assignments = [f'#{key} = :{key}' for key in updates]
        assignments.append('updatedAt = :updatedAt')
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET ' + ', '.join(assignments),
            ExpressionAttributeNames=names,
            ExpressionAttributeValues=values
        )
        item = table.get_item(Key={'PK': pk, 'SK': 'PROFILE'}).get('Item', {})
        return build_response(200, public_profile(item))

    # A short-lived, authenticated server session scopes one physical scan.
    if path == '/scan-sessions' and method == 'POST':
        now = int(time.time())
        session_id = str(uuid.uuid4())
        expires_at = now + 120
        table.put_item(
            Item={
                'PK': pk,
                'SK': f'SCAN#{session_id}',
                'sessionId': session_id,
                'status': 'OPEN',
                'createdAt': now,
                'expiresAt': expires_at,
            },
            ConditionExpression='attribute_not_exists(PK)',
        )
        return build_response(201, {
            'sessionId': session_id,
            'status': 'OPEN',
            'expiresAt': expires_at,
        })

    scan_session_match = re.fullmatch(r'/scan-sessions/([A-Fa-f0-9-]{36})', path)
    if scan_session_match and method == 'GET':
        session = table.get_item(
            Key=scan_session_key(user_id, scan_session_match.group(1)),
            ConsistentRead=True,
        ).get('Item')
        if not session:
            return build_response(404, {'status': 'SESSION_NOT_FOUND'})
        if session.get('expiresAt', 0) <= int(time.time()):
            return build_response(410, {'status': 'EXPIRED_SCAN_SESSION'})
        return build_response(200, {
            'sessionId': session['sessionId'],
            'status': session.get('status'),
            'expiresAt': session.get('expiresAt'),
            **({'resultStatus': session['resultStatus']} if 'resultStatus' in session else {}),
        })

    # Route: GET /cards
    if path == '/cards' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'CARD#'}
        )
        return build_response(200, {'cards': [public_card(card) for card in resp.get('Items', [])]})

    # POST /cards/register is the canonical registration route. /cards/link is
    # retained for existing clients and accepts the legacy RF-hex form.
    if path in ('/cards/register', '/cards/link') and method == 'POST':
        card_uid = normalize_rfid_uid(body.get('uid', body.get('cardUid')))
        if card_uid:
            card_ref = f"RF-{card_uid.replace(':', '')}"
        else:
            card_ref = body.get('cardReference')
            card_uid = uid_from_card_reference(card_ref)
        if not card_uid:
            return build_response(400, {'error': 'A valid 4-byte, 7-byte, or 10-byte RFID UID is required'})
        existing = table.query(
            IndexName='GSI1',
            KeyConditionExpression='GSI1PK = :gpk',
            ExpressionAttributeValues={':gpk': f"CARD#{card_ref}"}
        ).get('Items', [])
        if existing:
            return build_response(409, {'error': 'This physical card is already registered'})
        card_id = f"CARD-{str(uuid.uuid4())[:6].upper()}"
        label = body.get('label', 'Physical card')
        if not isinstance(label, str) or not label.strip() or len(label) > 80:
            return build_response(400, {'error': 'label must be a non-empty string under 80 characters'})

        card_item = {
            'PK': pk,
            'SK': f"CARD#{card_id}",
            'GSI1PK': f"CARD#{card_ref}",
            'GSI1SK': 'PENDING_REGISTRATION',
            'cardId': card_id,
            'cardUid': card_uid,
            'cardReference': card_ref,
            'status': 'PENDING_REGISTRATION',
            'physicalVerificationStatus': 'PENDING',
            'label': label.strip(),
            'version': 1,
            'syncStatus': 'NOT_REQUIRED',
            'registeredAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'linkedAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        }
        reservation = {
            'PK': f'CARD#{card_ref}',
            'SK': 'OWNER',
            'userId': user_id,
            'cardId': card_id
        }
        try:
            table.meta.client.transact_write_items(TransactItems=[
                {
                    'Put': {
                        'TableName': TABLE_NAME,
                        'Item': serialize_ddb_map(card_item),
                        'ConditionExpression': 'attribute_not_exists(PK)'
                    }
                },
                {
                    'Put': {
                        'TableName': TABLE_NAME,
                        'Item': serialize_ddb_map(reservation),
                        'ConditionExpression': 'attribute_not_exists(PK)'
                    }
                }
            ])
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') in (
                    'TransactionCanceledException', 'ConditionalCheckFailedException'):
                return build_response(409, {'error': 'This physical card is already registered'})
            raise
        return build_response(201, public_card(card_item))

    if path == '/cards/verify' and method == 'POST':
        card_id = body.get('cardId')
        if not isinstance(card_id, str) or not re.fullmatch(r'CARD-[A-F0-9]{6}', card_id):
            return build_response(400, {'error': 'A valid cardId is required'})
        key = {'PK': pk, 'SK': f'CARD#{card_id}'}
        card = table.get_item(Key=key).get('Item')
        if not card:
            return build_response(404, {'error': 'Card not found'})
        return build_response(409, {
            'error': 'Physical verification requires an authenticated scan session at POST /card/scan.'
        })

    if path == '/cards/activate' and method == 'POST':
        card_id = body.get('cardId')
        if not isinstance(card_id, str) or not re.fullmatch(r'CARD-[A-F0-9]{6}', card_id):
            return build_response(400, {'error': 'A valid cardId is required'})
        key = {'PK': pk, 'SK': f'CARD#{card_id}'}
        card = table.get_item(Key=key).get('Item')
        if not card:
            return build_response(404, {'error': 'Card not found'})
        if (card.get('status') != 'VERIFIED' or
                card.get('physicalVerificationStatus') != 'VERIFIED'):
            return build_response(409, {'error': 'A physical scan is required before activation'})
        table.update_item(
            Key=key,
            UpdateExpression='SET #status = :active, GSI1SK = :active, syncStatus = :notRequired',
            ConditionExpression='#status = :verified',
            ExpressionAttributeNames={'#status': 'status'},
            ExpressionAttributeValues={
                ':verified': 'VERIFIED',
                ':active': 'ACTIVE',
                ':notRequired': 'NOT_REQUIRED'
            }
        )
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET isCardLinked = :val',
            ExpressionAttributeValues={':val': True}
        )
        return build_response(200, {'cardId': card_id, 'status': 'ACTIVE'})

    # Route: POST /cards/unlink
    if path == '/cards/unlink' and method == 'POST':
        card_id = body.get('cardId')
        if not isinstance(card_id, str) or not re.fullmatch(r'CARD-[A-F0-9]{6}', card_id):
            return build_response(400, {'error': 'A valid cardId is required'})
        key = {'PK': pk, 'SK': f"CARD#{card_id}"}
        card = table.get_item(Key=key).get('Item')
        if not card:
            return build_response(404, {'error': 'Card not found'})
        if card.get('status') == 'REVOKED':
            return build_response(409, {'error': 'Card is already revoked'})
        table.update_item(
            Key=key,
            UpdateExpression='SET #status = :revoked, GSI1SK = :gsi, revokedAt = :time',
            ExpressionAttributeNames={'#status': 'status'},
            ExpressionAttributeValues={
                ':revoked': 'REVOKED', ':gsi': 'REVOKED',
                ':time': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
            }
        )
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'CARD#'}
        )
        has_cards = any(card.get('status') == 'ACTIVE' for card in resp.get('Items', []))
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET isCardLinked = :val',
            ExpressionAttributeValues={':val': has_cards}
        )
        return build_response(200, {'cardId': card_id, 'status': 'REVOKED'})

    # Route: GET /documents
    if path == '/documents' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'DOC#'}
        )
        docs = []
        for doc in resp.get('Items', []):
            status = doc.get('status', 'UPLOADED')
            if status == 'PENDING':
                started_at = doc.get('uploadStartedAt')
                if (isinstance(started_at, int) and not isinstance(started_at, bool) and
                        started_at <= int(time.time()) - 3600):
                    try:
                        cancel_pending_document_upload(user_id, doc.get('id'), doc)
                    except (ClientError, ValueError):
                        logger.error('stale_document_upload_cleanup_failed')
                        return build_response(503, {'error': 'Stale upload cleanup could not be confirmed; retry the vault request'})
                continue
            if status == 'CANCELLED':
                try:
                    cancel_pending_document_upload(user_id, doc.get('id'), doc)
                except (ClientError, ValueError):
                    logger.error('cancelled_document_cleanup_failed')
                    return build_response(503, {'error': 'Cancelled upload cleanup could not be confirmed; retry the vault request'})
                continue
            if status != 'UPLOADED':
                continue
            download_url = None
            if (isinstance(doc.get('s3Key'), str) and
                    doc['s3Key'].startswith(f'vault/{user_id}/')):
                download_url = document_download_url(doc)
            docs.append(public_document(doc, download_url))
        return build_response(200, {'documents': docs})

    # Route: POST /documents/upload-url
    if path == '/documents/upload-url' and method == 'POST':
        file_name = body.get('fileName')
        title = body.get('title')
        category = body.get('category')
        content_type = body.get('contentType')
        file_size = body.get('fileSizeBytes')
        privacy = body.get('privacy', 'PRIVATE')
        if not valid_document_file_name(file_name):
            return build_response(400, {'error': 'fileName must be a basename without control characters and no longer than 255 characters'})
        if not isinstance(title, str) or not title.strip() or len(title) > 120:
            return build_response(400, {'error': 'title must be a non-empty string under 120 characters'})
        if not isinstance(category, str) or category not in DOCUMENT_CATEGORIES:
            return build_response(400, {'error': 'Unsupported document category'})
        expected_type = document_mime_type(file_name)
        if expected_type is None:
            return build_response(400, {'error': 'Unsupported document format'})
        if content_type != expected_type:
            return build_response(400, {'error': 'contentType does not match the file extension'})
        if not isinstance(privacy, str) or privacy not in PERMISSION_VALUES:
            return build_response(400, {'error': 'privacy must be PRIVATE, PUBLIC, or APPROVAL_REQUIRED'})
        if (isinstance(file_size, bool) or not isinstance(file_size, int) or
                not 1 <= file_size <= MAX_DOCUMENT_SIZE_BYTES):
            return build_response(400, {'error': 'fileSizeBytes must be between 1 byte and 25 MB'})
        doc_id = str(uuid.uuid4())
        extension = os.path.splitext(file_name)[1][1:].lower()
        s3_key = f"vault/{user_id}/{doc_id}.{extension}"

        presigned_url = s3.generate_presigned_url(
            'put_object',
            Params={
                'Bucket': BUCKET_NAME,
                'Key': s3_key,
                'ContentType': content_type,
                'ContentLength': file_size
            },
            ExpiresIn=DOCUMENT_UPLOAD_URL_TTL_SECONDS
        )
        doc_item = {
            'PK': pk,
            'SK': f"DOC#{doc_id}",
            'id': doc_id,
            'ownerSub': user_id,
            'title': title.strip(),
            'category': category,
            'fileName': file_name,
            'mimeType': content_type,
            'privacy': privacy,
            'fileSizeBytes': file_size,
            's3Key': s3_key,
            'status': 'PENDING',
            'uploadStartedAt': int(time.time())
        }
        try:
            table.put_item(
                Item=doc_item,
                ConditionExpression='attribute_not_exists(PK) AND attribute_not_exists(SK)'
            )
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') == 'ConditionalCheckFailedException':
                return build_response(409, {'error': 'Document upload identifier already exists; retry the upload'})
            raise
        return build_response(200, {'uploadUrl': presigned_url, 'document': public_document(doc_item)})

    # Route: POST /documents/complete
    if path == '/documents/complete' and method == 'POST':
        doc_id = body.get('id')
        if not valid_document_id(doc_id):
            return build_response(400, {'error': 'A valid document id is required'})
        key = {'PK': pk, 'SK': f'DOC#{doc_id}'}
        doc = table.get_item(Key=key, ConsistentRead=True).get('Item')
        if not doc or doc.get('ownerSub') != user_id:
            return build_response(404, {'error': 'Document upload not found'})
        if doc.get('status') == 'UPLOADED':
            return build_response(200, {'document': public_document(doc), 'uploaded': True})
        if doc.get('status') != 'PENDING':
            return build_response(409, {'error': 'This document upload is no longer pending'})
        s3_key = doc.get('s3Key')
        expected_prefix = f'vault/{user_id}/'
        if not isinstance(s3_key, str) or not s3_key.startswith(expected_prefix):
            return build_response(409, {'error': 'Document storage metadata is invalid'})

        try:
            stored_object = s3.head_object(Bucket=BUCKET_NAME, Key=s3_key)
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') in ('404', 'NoSuchKey', 'NotFound'):
                return build_response(409, {'error': 'The uploaded file could not be found in the private vault'})
            raise

        if (stored_object.get('ContentLength') != doc.get('fileSizeBytes') or
                stored_object.get('ContentType') != doc.get('mimeType')):
            try:
                cancel_pending_document_upload(user_id, doc_id, doc)
            except ClientError:
                logger.error('document_upload_validation_cleanup_failed')
                return build_response(503, {'error': 'Uploaded file validation failed and cleanup could not be confirmed'})
            return build_response(409, {'error': 'Uploaded file metadata does not match the authorized upload'})
        extension = os.path.splitext(doc.get('fileName', ''))[1][1:].lower()
        if extension not in ('txt', 'csv'):
            response = s3.get_object(
                Bucket=BUCKET_NAME,
                Key=s3_key,
                Range='bytes=0-1023'
            )
            body_stream = response['Body']
            try:
                prefix = body_stream.read(1024)
            finally:
                body_stream.close()
            if not document_content_matches(doc.get('fileName', ''), prefix):
                try:
                    cancel_pending_document_upload(user_id, doc_id, doc)
                except ClientError:
                    logger.error('document_upload_signature_cleanup_failed')
                    return build_response(503, {'error': 'Uploaded file validation failed and cleanup could not be confirmed'})
                return build_response(400, {'error': 'File contents do not match the selected document format'})

        uploaded_at = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        try:
            table.update_item(
                Key=key,
                UpdateExpression='SET #status = :uploaded, uploadedAt = :uploadedAt',
                ConditionExpression='#status = :pending AND ownerSub = :ownerSub',
                ExpressionAttributeNames={'#status': 'status'},
                ExpressionAttributeValues={
                    ':pending': 'PENDING',
                    ':uploaded': 'UPLOADED',
                    ':uploadedAt': uploaded_at,
                    ':ownerSub': user_id
                }
            )
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') == 'ConditionalCheckFailedException':
                current = table.get_item(Key=key, ConsistentRead=True).get('Item')
                if current and current.get('status') == 'UPLOADED':
                    return build_response(200, {'document': public_document(current), 'uploaded': True})
                return build_response(409, {'error': 'Document upload was cancelled or already finalized'})

            current = table.get_item(Key=key, ConsistentRead=True).get('Item')
            if current and current.get('status') == 'UPLOADED':
                return build_response(200, {'document': public_document(current), 'uploaded': True})
            if current and current.get('status') == 'PENDING':
                try:
                    cancel_pending_document_upload(user_id, doc_id, current)
                except ClientError:
                    logger.error('document_upload_finalization_cleanup_failed')
            logger.error('document_upload_finalization_failed')
            return build_response(503, {'error': 'Upload completion could not be confirmed; retry or cancel the pending upload'})

        doc['status'] = 'UPLOADED'
        doc['uploadedAt'] = uploaded_at
        return build_response(200, {'document': public_document(doc), 'uploaded': True})

    # Route: POST /documents/cancel-upload
    if path == '/documents/cancel-upload' and method == 'POST':
        doc_id = body.get('id')
        if not valid_document_id(doc_id):
            return build_response(400, {'error': 'A valid document id is required'})
        key = {'PK': pk, 'SK': f'DOC#{doc_id}'}
        doc = table.get_item(Key=key, ConsistentRead=True).get('Item')
        if not doc or doc.get('ownerSub') != user_id:
            return build_response(404, {'error': 'Document upload not found'})
        if doc.get('status') == 'UPLOADED':
            return build_response(409, {'error': 'The document upload has already completed'})
        if doc.get('status') not in ('PENDING', 'CANCELLED'):
            return build_response(409, {'error': 'The document upload can no longer be cancelled'})

        try:
            cancelled = cancel_pending_document_upload(user_id, doc_id, doc)
        except ValueError:
            return build_response(409, {'error': 'Document storage metadata is invalid'})
        except ClientError:
            logger.error('document_upload_cancellation_failed')
            return build_response(503, {'error': 'Pending upload cleanup could not be confirmed; retry cancellation'})
        if not cancelled:
            return build_response(409, {'error': 'The document upload has already completed'})
        return build_response(200, {'id': doc_id, 'cancelled': True})

    # Route: POST /documents/delete
    if path == '/documents/delete' and method == 'POST':
        doc_id = body.get('id')
        if not valid_document_id(doc_id):
            return build_response(400, {'error': 'A valid document id is required'})
        key = {'PK': pk, 'SK': f'DOC#{doc_id}'}
        doc = table.get_item(Key=key).get('Item')
        if not doc:
            return build_response(404, {'error': 'Document not found'})
        s3_key = doc.get('s3Key')
        if not isinstance(s3_key, str) or not s3_key.startswith(f'vault/{user_id}/'):
            return build_response(409, {'error': 'Document storage metadata is invalid'})
        s3.delete_object(Bucket=BUCKET_NAME, Key=s3_key)
        table.delete_item(Key=key)
        return build_response(200, {'id': doc_id, 'deleted': True})

    # Route: GET /access/requests
    if path == '/access/requests' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'REQ#'}
        )
        requests = []
        for request in resp.get('Items', []):
            requests.append({
                key: request[key] for key in (
                    'requestId', 'requesterName', 'purpose', 'requestedFields',
                    'requestedDocuments', 'status', 'requestedAt', 'expiresAt'
                ) if key in request
            })
        return build_response(200, {'requests': requests})

    if path == '/access/request' and method == 'POST':
        card_ref = body.get('cardReference')
        requested_fields = body.get('requestedFields')
        requested_documents = body.get('requestedDocuments', [])
        purpose = body.get('purpose')
        expires_at = consent_expiry(body.get('expiresAt'))
        if not is_valid_card_reference(card_ref):
            return build_response(400, {'error': 'A valid cardReference is required'})
        if (not isinstance(requested_fields, list) or not requested_fields or
                any(not isinstance(field, str) or field not in FIELD_NAMES
                    for field in requested_fields) or
                len(set(requested_fields)) != len(requested_fields)):
            return build_response(400, {'error': 'requestedFields must contain unique supported fields'})
        if (not isinstance(requested_documents, list) or len(requested_documents) > 50 or
                any(not isinstance(doc_id, str) for doc_id in requested_documents) or
                len(set(requested_documents)) != len(requested_documents)):
            return build_response(400, {'error': 'requestedDocuments must contain unique document ids'})
        if not isinstance(purpose, str) or not purpose.strip() or len(purpose) > 500:
            return build_response(400, {'error': 'purpose must be a non-empty string under 500 characters'})
        if expires_at is None:
            return build_response(400, {'error': 'expiresAt must be a future Unix timestamp within 24 hours'})
        card = load_card_by_reference(card_ref.upper(), active_only=True)
        if not card:
            return build_response(404, {'error': 'No active card is registered'})
        owner_pk = card.get('PK')
        if not isinstance(owner_pk, str) or not owner_pk.startswith('USER#'):
            return build_response(409, {'error': 'Card ownership record is invalid'})
        if owner_pk == pk:
            return build_response(400, {'error': 'You cannot request access to your own identity'})
        owner_permissions = table.get_item(
            Key={'PK': owner_pk, 'SK': 'PERMISSIONS'}
        ).get('Item', {}).get('fieldPermissions', {})
        for doc_id in requested_documents:
            if not valid_document_id(doc_id):
                return build_response(400, {'error': 'A requested document id is invalid'})
            requested_doc = table.get_item(
                Key={'PK': owner_pk, 'SK': f'DOC#{doc_id}'},
                ConsistentRead=True
            ).get('Item')
            if (not requested_doc or
                    requested_doc.get('status', 'UPLOADED') != 'UPLOADED'):
                return build_response(404, {'error': 'A requested document was not found'})
            category = requested_doc.get('category', 'other')
            perm_key = {
                'identity': 'identityDocuments',
                'educational': 'educationalRecords',
                'medical': 'medicalRecords',
            }.get(category, f'{category}Records')
            category_permission = owner_permissions.get(perm_key, 'PRIVATE')
            document_permission = requested_doc.get('privacy', 'PRIVATE')
            if (category_permission == 'PRIVATE' or
                    document_permission == 'PRIVATE'):
                return build_response(403, {'error': 'A private document cannot be requested'})

        request_id = str(uuid.uuid4())
        now = int(time.time())
        request_item = {
            'PK': owner_pk,
            'SK': f'REQ#{request_id}',
            'requestId': request_id,
            'requesterId': user_id,
            'requesterName': email or 'Verified DIGIID user',
            'purpose': purpose.strip(),
            'requestedFields': requested_fields,
            'requestedDocuments': requested_documents,
            'status': 'PENDING',
            'requestedAt': now,
            'expiresAt': expires_at
        }
        table.put_item(Item=request_item)
        return build_response(201, {
            'requestId': request_id,
            'status': 'PENDING',
            'expiresAt': expires_at
        })

    # Route: POST /access/consent
    if path == '/access/consent' and method == 'POST':
        req_id = body.get('requestId')
        status = body.get('status')
        approved_fields = body.get('approvedFields', {})
        approved_documents = body.get('approvedDocuments', [])
        if not isinstance(req_id, str):
            return build_response(400, {'error': 'requestId is required'})
        try:
            uuid.UUID(req_id)
        except (ValueError, TypeError, AttributeError):
            return build_response(400, {'error': 'requestId is invalid'})
        if status not in ('APPROVED', 'REJECTED'):
            return build_response(400, {'error': 'status must be APPROVED or REJECTED'})
        request_key = {'PK': pk, 'SK': f'REQ#{req_id}'}
        request_item = table.get_item(Key=request_key, ConsistentRead=True).get('Item')
        if not request_item:
            return build_response(404, {'error': 'Access request not found'})
        if request_item.get('status') != 'PENDING':
            return build_response(409, {'error': 'Access request has already been decided'})
        if request_item.get('expiresAt', 0) <= int(time.time()):
            table.update_item(
                Key=request_key,
                UpdateExpression='SET #status = :expired',
                ExpressionAttributeNames={'#status': 'status'},
                ExpressionAttributeValues={':expired': 'EXPIRED'}
            )
            return build_response(410, {'error': 'Access request has expired'})
        requester_id = request_item.get('requesterId')
        requested_fields = set(request_item.get('requestedFields', []))
        requested_documents = set(request_item.get('requestedDocuments', []))
        if not isinstance(requester_id, str) or not requester_id:
            return build_response(409, {'error': 'Access request is missing its requester'})
        if not isinstance(approved_fields, dict) or any(
                field not in requested_fields or not isinstance(value, bool)
                for field, value in approved_fields.items()):
            return build_response(400, {'error': 'approvedFields must be boolean decisions for requested fields'})
        if (not isinstance(approved_documents, list) or
                any(not isinstance(doc_id, str) for doc_id in approved_documents) or
                any(doc_id not in requested_documents for doc_id in approved_documents)):
            return build_response(400, {'error': 'approvedDocuments must be requested document ids'})
        approved_fields = {
            field: status == 'APPROVED' and approved_fields.get(field, False)
            for field in requested_fields
        }
        if status == 'REJECTED':
            approved_documents = []

        timestamp = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        consent_item = {
            'PK': pk,
            'SK': f"CONSENT#{requester_id}#{req_id}",
            'requestId': req_id,
            'approvedFields': approved_fields,
            'approvedDocuments': approved_documents,
            'expiresAt': request_item['expiresAt'],
            'status': status,
            'updatedAt': timestamp
        }
        audit_item = {
            'PK': pk,
            'SK': f"LOG#{int(time.time()*1000)}#{uuid.uuid4()}",
            'requestId': req_id,
            'requesterId': requester_id,
            'requesterName': request_item.get('requesterName', ''),
            'purpose': request_item.get('purpose', ''),
            'sharedFields': [k for k, v in approved_fields.items() if v] if status == 'APPROVED' else [],
            'sharedDocuments': approved_documents,
            'status': status,
            'timestamp': timestamp,
            'expiresAt': request_item['expiresAt']
        }
        try:
            table.meta.client.transact_write_items(TransactItems=[
            {
                'Put': {
                    'TableName': TABLE_NAME,
                    'Item': serialize_ddb_map(consent_item),
                    'ConditionExpression': 'attribute_not_exists(PK)'
                }
            },
            {
                'Update': {
                    'TableName': TABLE_NAME,
                    'Key': serialize_ddb_map(request_key),
                    'UpdateExpression': 'SET #status = :status, decidedAt = :decidedAt',
                    'ConditionExpression': '#status = :pending',
                    'ExpressionAttributeNames': {'#status': 'status'},
                    'ExpressionAttributeValues': serialize_ddb_map({
                        ':pending': 'PENDING',
                        ':status': status,
                        ':decidedAt': timestamp
                    })
                }
            },
            {
                'Put': {
                    'TableName': TABLE_NAME,
                    'Item': serialize_ddb_map(audit_item),
                    'ConditionExpression': 'attribute_not_exists(PK)'
                }
            }
            ])
        except ClientError as exc:
            if exc.response.get('Error', {}).get('Code') == 'TransactionCanceledException':
                return build_response(409, {'error': 'Access request was already decided'})
            raise
        return build_response(200, {'message': 'Consent recorded', 'status': status})

    # Route: GET /access/history
    if path == '/access/history' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'LOG#'},
            ScanIndexForward=False
        )
        history = []
        for item in resp.get('Items', []):
            history.append({
                key: item[key] for key in (
                    'requestId', 'requesterName', 'purpose', 'sharedFields',
                    'sharedDocuments', 'accessedFields', 'accessedDocuments',
                    'cardReference', 'status', 'timestamp', 'expiresAt'
                ) if key in item
            })
        return build_response(200, {'history': history})

    return build_response(404, {'error': f"Route not found: {method} {path}"})

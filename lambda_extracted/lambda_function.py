import json
import os
import time
import uuid
import boto3

dynamodb = boto3.resource('dynamodb', region_name=os.environ.get('AWS_REGION', 'ap-southeast-2'))
s3 = boto3.client('s3', region_name=os.environ.get('AWS_REGION', 'ap-southeast-2'))

TABLE_NAME = os.environ.get('TABLE_NAME', 'digiid-data')
BUCKET_NAME = os.environ.get('BUCKET_NAME', 'digiid-vault-721449415246-aps2')
table = dynamodb.Table(TABLE_NAME)

DEFAULT_PERMISSIONS = {
    'name': 'PUBLIC',
    'digiId': 'PUBLIC',
    'photo': 'PUBLIC',
    'bloodGroup': 'APPROVAL_REQUIRED',
    'phone': 'APPROVAL_REQUIRED',
    'dateOfBirth': 'APPROVAL_REQUIRED',
    'medicalRecords': 'APPROVAL_REQUIRED',
    'identityDocuments': 'PRIVATE',
    'educationalRecords': 'APPROVAL_REQUIRED'
}

def build_response(status_code, body):
    return {
        'statusCode': status_code,
        'headers': {
            'Content-Type': 'application/json',
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Headers': 'Content-Type,Authorization,X-Amz-Date,X-Api-Key,X-Amz-Security-Token,x-demo-user-id,x-demo-user-email,x-requester-id',
            'Access-Control-Allow-Methods': 'GET,POST,PUT,DELETE,OPTIONS'
        },
        'body': json.dumps(body)
    }

def get_user_id(event):
    # Cognito Authorizer JWT claims
    try:
        claims = event.get('requestContext', {}).get('authorizer', {}).get('jwt', {}).get('claims', {})
        sub = claims.get('sub')
        if sub:
            return sub, claims.get('email', '')
    except Exception:
        pass
    # Header fallback
    headers = event.get('headers', {}) or {}
    demo_user = headers.get('x-demo-user-id') or headers.get('X-Demo-User-Id')
    demo_email = headers.get('x-demo-user-email') or headers.get('X-Demo-User-Email') or 'citizen@digiid.internal'
    if demo_user:
        return demo_user, demo_email
    return None, None

def handler(event, context):
    print("Received event:", json.dumps(event))
    method = event.get('requestContext', {}).get('http', {}).get('method', '')
    path = event.get('requestContext', {}).get('http', {}).get('path', '')

    if method == 'OPTIONS':
        return build_response(200, {'message': 'OK'})

    # -------------------------------------------------------------
    # 1. CORE SCAN & RETRIEVAL WORKFLOW (MOBILE / SCANNER CLIENT)
    # -------------------------------------------------------------
    # POST /card/scan - Takes cardReference or cardId and evaluates permissions
    if path == '/card/scan' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        card_ref = body.get('cardReference', '').strip()
        requester_id = body.get('requesterId', 'scanner-device-01')
        requester_name = body.get('requesterName', 'Authorized Scanner App')

        if not card_ref:
            return build_response(400, {'error': 'cardReference is required'})

        # Lookup card in GSI1
        gsi_resp = table.query(
            IndexName='GSI1',
            KeyConditionExpression='GSI1PK = :gpk AND GSI1SK = :gsk',
            ExpressionAttributeValues={
                ':gpk': f"CARD#{card_ref}",
                ':gsk': 'ACTIVE'
            }
        )
        items = gsi_resp.get('Items', [])
        if not items:
            return build_response(404, {
                'error': 'Card not found or inactive',
                'cardReference': card_ref,
                'status': 'REVOKED_OR_UNKNOWN'
            })

        card = items[0]
        user_pk = card.get('PK') # e.g. USER#<subId>

        # Fetch Owner Profile
        prof_resp = table.get_item(Key={'PK': user_pk, 'SK': 'PROFILE'})
        profile = prof_resp.get('Item', {})

        # Fetch Owner Permission Settings
        perm_resp = table.get_item(Key={'PK': user_pk, 'SK': 'PERMISSIONS'})
        perms = perm_resp.get('Item', {}).get('fieldPermissions', DEFAULT_PERMISSIONS)

        # Fetch Active Consents for this requester
        consent_resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': user_pk, ':sk': f"CONSENT#{requester_id}"}
        )
        approved_by_consent = {}
        for c in consent_resp.get('Items', []):
            approved_by_consent.update(c.get('approvedFields', {}))

        # Evaluate what fields are accessible
        accessible_data = {
            'digiId': profile.get('digiId'),
            'cardReference': card_ref,
            'cardLabel': card.get('label'),
            'cardVersion': card.get('version', 1),
            'syncStatus': card.get('syncStatus', 'SYNCED'),
            'status': card.get('status')
        }
        approval_required_fields = []
        restricted_fields = []

        all_fields = {
            'name': profile.get('name'),
            'bloodGroup': profile.get('bloodGroup'),
            'dateOfBirth': profile.get('dateOfBirth'),
            'phone': profile.get('phone'),
            'email': profile.get('email')
        }

        for field_name, value in all_fields.items():
            perm = perms.get(field_name, 'APPROVAL_REQUIRED')
            if perm == 'PUBLIC':
                accessible_data[field_name] = value
            elif perm == 'APPROVAL_REQUIRED':
                # Check if prior consent exists
                if approved_by_consent.get(field_name) is True:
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
            category = doc.get('category', 'other')
            perm_key = f"{category}Records" if not category.endswith('s') else category
            perm = perms.get(perm_key, 'APPROVAL_REQUIRED')

            can_access = False
            if perm == 'PUBLIC':
                can_access = True
            elif perm == 'APPROVAL_REQUIRED' and approved_by_consent.get(perm_key) is True:
                can_access = True

            if can_access and 's3Key' in doc:
                doc_copy = dict(doc)
                doc_copy['downloadUrl'] = s3.generate_presigned_url(
                    'get_object',
                    Params={'Bucket': BUCKET_NAME, 'Key': doc['s3Key']},
                    ExpiresIn=900
                )
                accessible_documents.append(doc_copy)
            elif perm == 'APPROVAL_REQUIRED':
                approval_required_fields.append(f"{category.capitalize()} Documents ({doc.get('title')})")
            else:
                restricted_fields.append(f"{category.capitalize()} Documents")

        # Log scan access event in Audit History
        scan_log = {
            'PK': user_pk,
            'SK': f"SCAN#{int(time.time()*1000)}",
            'cardReference': card_ref,
            'requesterId': requester_id,
            'requesterName': requester_name,
            'accessedFields': list(accessible_data.keys()),
            'timestamp': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'status': 'SUCCESS'
        }
        table.put_item(Item=scan_log)

        return build_response(200, {
            'authorizedIdentity': accessible_data,
            'authorizedDocuments': accessible_documents,
            'approvalRequiredFields': list(set(approval_required_fields)),
            'privateFieldsWithheld': list(set(restricted_fields)),
            'ownerSub': profile.get('sub'),
            'scanTimestamp': scan_log['timestamp']
        })

    # -------------------------------------------------------------
    # 2. ESP32 HARDWARE SYNC & VERIFICATION API
    # -------------------------------------------------------------
    # GET /hardware/card-status?ref=...
    if path == '/hardware/card-status' and method == 'GET':
        query_params = event.get('queryStringParameters', {}) or {}
        card_ref = query_params.get('ref')
        if not card_ref:
            return build_response(400, {'error': 'ref query parameter is required'})

        gsi_resp = table.query(
            IndexName='GSI1',
            KeyConditionExpression='GSI1PK = :gpk AND GSI1SK = :gsk',
            ExpressionAttributeValues={
                ':gpk': f"CARD#{card_ref}",
                ':gsk': 'ACTIVE'
            }
        )
        items = gsi_resp.get('Items', [])
        if not items:
            return build_response(404, {'status': 'NOT_REGISTERED_OR_REVOKED'})
        card = items[0]
        return build_response(200, {
            'cardReference': card_ref,
            'status': card.get('status'),
            'version': card.get('version', 1),
            'syncStatus': card.get('syncStatus', 'SYNCED'),
            'lastVerified': card.get('lastVerified', time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        })

    # POST /hardware/card-sync - Hardware marks card written and synced
    if path == '/hardware/card-sync' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        card_ref = body.get('cardReference')
        version = body.get('version', 1)
        if not card_ref:
            return build_response(400, {'error': 'cardReference required'})

        # Find card to update
        gsi_resp = table.query(
            IndexName='GSI1',
            KeyConditionExpression='GSI1PK = :gpk AND GSI1SK = :gsk',
            ExpressionAttributeValues={
                ':gpk': f"CARD#{card_ref}",
                ':gsk': 'ACTIVE'
            }
        )
        items = gsi_resp.get('Items', [])
        if not items:
            return build_response(404, {'error': 'Card not found'})
        card = items[0]
        table.update_item(
            Key={'PK': card['PK'], 'SK': card['SK']},
            UpdateExpression='SET syncStatus = :synced, version = :v, lastHardwareSync = :t',
            ExpressionAttributeValues={
                ':synced': 'SYNCED',
                ':v': version,
                ':t': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
            }
        )
        return build_response(200, {'message': 'Hardware sync verified', 'cardReference': card_ref, 'version': version})

    # -------------------------------------------------------------
    # 3. CITIZEN / WEB MANAGEMENT & AUTHENTICATED ENDPOINTS
    # -------------------------------------------------------------
    user_id, email = get_user_id(event)
    if not user_id:
        return build_response(401, {'error': 'Unauthorized: Valid Cognito JWT or Identity token required'})

    pk = f"USER#{user_id}"

    # Route: GET /permissions
    if path == '/permissions' and method == 'GET':
        resp = table.get_item(Key={'PK': pk, 'SK': 'PERMISSIONS'})
        item = resp.get('Item')
        if not item:
            item = {
                'PK': pk,
                'SK': 'PERMISSIONS',
                'fieldPermissions': DEFAULT_PERMISSIONS,
                'updatedAt': int(time.time())
            }
            table.put_item(Item=item)
        return build_response(200, item)

    # Route: PUT /permissions (Website data permissions control)
    if path == '/permissions' and (method == 'PUT' or method == 'POST'):
        body = json.loads(event.get('body') or '{}')
        field_perms = body.get('fieldPermissions', DEFAULT_PERMISSIONS)
        table.put_item(Item={
            'PK': pk,
            'SK': 'PERMISSIONS',
            'fieldPermissions': field_perms,
            'updatedAt': int(time.time())
        })
        # Mark linked cards as REQUIRES_SYNC to alert hardware station if version bumped
        card_resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'CARD#'}
        )
        for card in card_resp.get('Items', []):
            new_ver = card.get('version', 1) + 1
            table.update_item(
                Key={'PK': pk, 'SK': card['SK']},
                UpdateExpression='SET syncStatus = :ss, version = :v',
                ExpressionAttributeValues={':ss': 'REQUIRES_SYNC', ':v': new_ver}
            )
        return build_response(200, {'message': 'Permissions updated in DynamoDB', 'fieldPermissions': field_perms})

    # Route: GET /profile
    if path == '/profile' and method == 'GET':
        resp = table.get_item(Key={'PK': pk, 'SK': 'PROFILE'})
        item = resp.get('Item')
        if not item:
            short_id = user_id[-6:].upper()
            item = {
                'PK': pk,
                'SK': 'PROFILE',
                'sub': user_id,
                'email': email,
                'name': 'Authorized Citizen',
                'digiId': f"DID-{short_id}-8810",
                'bloodGroup': 'O+',
                'dateOfBirth': '1998-05-14',
                'phone': '+61 400 123 456',
                'isCardLinked': False,
                'updatedAt': int(time.time())
            }
            table.put_item(Item=item)
        return build_response(200, item)

    # Route: PUT /profile
    if path == '/profile' and (method == 'PUT' or method == 'POST'):
        body = json.loads(event.get('body') or '{}')
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET #n = :n, bloodGroup = :b, dateOfBirth = :d, phone = :p, updatedAt = :u',
            ExpressionAttributeNames={'#n': 'name'},
            ExpressionAttributeValues={
                ':n': body.get('name', 'Authorized Citizen'),
                ':b': body.get('bloodGroup', 'O+'),
                ':d': body.get('dateOfBirth', '1998-05-14'),
                ':p': body.get('phone', '+61 400 123 456'),
                ':u': int(time.time())
            }
        )
        return build_response(200, {'message': 'Profile updated successfully'})

    # Route: GET /cards
    if path == '/cards' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'CARD#'}
        )
        return build_response(200, {'cards': resp.get('Items', [])})

    # Route: POST /cards/link
    if path == '/cards/link' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        card_ref = body.get('cardReference') or f"RF-{str(uuid.uuid4())[:8].upper()}"
        card_id = f"CARD-{str(uuid.uuid4())[:6].upper()}"
        label = body.get('label', 'Primary DIGIID Physical Card')

        card_item = {
            'PK': pk,
            'SK': f"CARD#{card_id}",
            'GSI1PK': f"CARD#{card_ref}",
            'GSI1SK': 'ACTIVE',
            'cardId': card_id,
            'cardReference': card_ref,
            'status': 'ACTIVE',
            'label': label,
            'version': 1,
            'syncStatus': 'SYNCED',
            'linkedAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        }
        table.put_item(Item=card_item)
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET isCardLinked = :val',
            ExpressionAttributeValues={':val': True}
        )
        return build_response(200, card_item)

    # Route: POST /cards/unlink
    if path == '/cards/unlink' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        card_id = body.get('cardId')
        if card_id:
            table.delete_item(Key={'PK': pk, 'SK': f"CARD#{card_id}"})
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'CARD#'}
        )
        has_cards = len(resp.get('Items', [])) > 0
        table.update_item(
            Key={'PK': pk, 'SK': 'PROFILE'},
            UpdateExpression='SET isCardLinked = :val',
            ExpressionAttributeValues={':val': has_cards}
        )
        return build_response(200, {'message': 'Card unlinked successfully'})

    # Route: GET /documents
    if path == '/documents' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'DOC#'}
        )
        docs = resp.get('Items', [])
        for doc in docs:
            if 's3Key' in doc:
                doc['downloadUrl'] = s3.generate_presigned_url(
                    'get_object',
                    Params={'Bucket': BUCKET_NAME, 'Key': doc['s3Key']},
                    ExpiresIn=900
                )
        return build_response(200, {'documents': docs})

    # Route: POST /documents/upload-url
    if path == '/documents/upload-url' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        doc_id = str(uuid.uuid4())
        file_name = body.get('fileName', 'document.pdf')
        s3_key = f"vault/{user_id}/{doc_id}_{file_name}"

        presigned_url = s3.generate_presigned_url(
            'put_object',
            Params={'Bucket': BUCKET_NAME, 'Key': s3_key, 'ContentType': body.get('contentType', 'application/pdf')},
            ExpiresIn=300
        )
        doc_item = {
            'PK': pk,
            'SK': f"DOC#{doc_id}",
            'id': doc_id,
            'title': body.get('title', file_name),
            'category': body.get('category', 'personal'),
            'fileName': file_name,
            'uploadedAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'fileSizeBytes': body.get('fileSizeBytes', 1048576),
            's3Key': s3_key
        }
        table.put_item(Item=doc_item)
        return build_response(200, {'uploadUrl': presigned_url, 'document': doc_item})

    # Route: POST /documents/delete
    if path == '/documents/delete' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        doc_id = body.get('id')
        if doc_id:
            table.delete_item(Key={'PK': pk, 'SK': f"DOC#{doc_id}"})
        return build_response(200, {'message': 'Document deleted successfully'})

    # Route: GET /access/requests
    if path == '/access/requests' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'REQ#'}
        )
        requests = resp.get('Items', [])
        return build_response(200, {'requests': requests})

    # Route: POST /access/consent
    if path == '/access/consent' and method == 'POST':
        body = json.loads(event.get('body') or '{}')
        req_id = body.get('requestId')
        status = body.get('status', 'APPROVED')
        approved_fields = body.get('approvedFields', {})
        requester_id = body.get('requesterId', 'scanner-device-01')

        # Record consent decision for scanner lookups
        consent_item = {
            'PK': pk,
            'SK': f"CONSENT#{requester_id}",
            'requestId': req_id,
            'approvedFields': approved_fields,
            'status': status,
            'updatedAt': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        }
        table.put_item(Item=consent_item)

        # Audit trail
        audit_item = {
            'PK': pk,
            'SK': f"LOG#{int(time.time()*1000)}",
            'requestId': req_id,
            'organizationName': body.get('organizationName', 'Partner Organization'),
            'purpose': body.get('purpose', 'Identity verification'),
            'sharedFields': [k for k, v in approved_fields.items() if v] if status == 'APPROVED' else [],
            'status': status,
            'timestamp': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
        }
        table.put_item(Item=audit_item)
        return build_response(200, {'message': 'Consent recorded', 'consent': consent_item, 'audit': audit_item})

    # Route: GET /access/history
    if path == '/access/history' and method == 'GET':
        resp = table.query(
            KeyConditionExpression='PK = :pk AND begins_with(SK, :sk)',
            ExpressionAttributeValues={':pk': pk, ':sk': 'LOG#'},
            ScanIndexForward=False
        )
        return build_response(200, {'history': resp.get('Items', [])})

    return build_response(404, {'error': f"Route not found: {method} {path}"})

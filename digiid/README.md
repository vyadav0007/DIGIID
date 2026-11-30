# DIGIID prototype

## Flutter app setup

Use the Flutter SDK configured for this workspace and run the commands from
`digiid/`:

```powershell
flutter pub get
flutter analyze
flutter test
```

Backend checks (from the repository root):

```powershell
python -m py_compile backend\lambda_function.py main.py
python -m unittest backend.test_lambda_function
```

The Cognito User Pool, app client, API Gateway URL, and S3 bucket are existing
public application configuration in `lib/constants/config.dart`; they are not
AWS credentials. Do not put AWS credentials, Cognito secrets, or user tokens in
source control. The app client must continue to use the existing User Pool
configuration.

## Private document vault uploads

The website and Flutter app support PDF, DOC/DOCX, XLS/XLSX, PPT/PPTX, TXT,
CSV, JPG/JPEG, PNG, WEBP, RTF, and OpenDocument ODT/ODS/ODP files up to
25 MiB (26,214,400 bytes). The backend validates filename, extension, MIME
type, exact byte count, and binary file signatures where applicable.

Uploads use an owner-scoped, 15-minute pre-signed PUT URL. Metadata begins in
`PENDING` and is hidden from listings and identity retrieval until the backend
confirms the uploaded S3 object's size and content type and marks the record
`UPLOADED`. Failed client uploads can cancel the pending record and remove its
S3 object. Pending uploads older than one hour are also cleaned up when the
owner next opens the vault, covering interrupted clients that could not submit
cancellation. Existing metadata without an upload status remains readable; no
table migration is required. New documents default to `PRIVATE`, and document
privacy is constrained by the owner's category permission as well.

The private S3 bucket retains its existing server-side encryption, public
access block, and website-origin CORS configuration. Downloads use
owner-authorized 15-minute pre-signed URLs. S3 storage and request charges
continue to apply to uploads, verification reads, downloads, and cleanup.
CloudTrail S3 data events and S3/CloudWatch request metrics should be enabled
for production audit and operational visibility.

## Local ESP32 reader

Flutter uses the `RfidReader` abstraction (`initialize`, `checkConnection`,
`startScan`, `cancelScan`, and `getScanResult`) with a mock development reader
and an ESP32 adapter. Development defaults to mock mode. Mock scans use
reserved `SYNTHETIC-` references and show an explicit simulation warning; those
references are rejected before any authenticated identity retrieval request.
For hardware scans, the ESP32 adapter converts a raw hexadecimal UID to the
backend reference format `RF-<UPPERCASE_HEX>` and rejects malformed UID values.

Select and configure the ESP32 adapter using Dart build defines, for example
for a development LAN prototype:

```powershell
flutter run --dart-define=RFID_READER=esp32 --dart-define=RFID_READER_BASE_URL=http://192.168.1.25 --dart-define=RFID_READER_TOKEN=your-local-token
```

Release builds never fall back to mock mode. The production reader is
deliberately disabled until a reviewed pairing/authentication protocol is
implemented: current ESP32 firmware uses plain HTTP and a shared token, and
the token is embedded in the client rather than secret. The screen reports a
reader configuration error instead of presenting simulated scans. Do not ship
the current reader protocol for production, even behind HTTPS, until stronger
pairing/authentication is implemented and reviewed.

The phone and ESP32 must be connected to the same trusted Wi-Fi network. From
the repository root, copy `hardware_esp32\secrets.h.example` to
`hardware_esp32\secrets.h`, then set the local Wi-Fi credentials and a random
reader token of at least 32 characters. The local header is ignored by Git.

The current ESP32 server uses plain HTTP and a shared static token. It is for
synthetic-data prototyping on a trusted LAN only; do not expose it to the public
internet or rely on it for production identity verification. Production needs
transport protection, stronger device pairing/authentication, replay
protection, and a reviewed card-proof protocol. Use Flutter as the scanning
interface; the website does not make browser requests to the ESP32.

## Security and verification limits

Card registration is owner-scoped and follows pending registration, owner
verification, then activation. The current reader reports a card UID; this is
not cryptographic proof that a card is genuine or unclonable. Consent is
request-scoped and consumed by the first scan that uses it; it expires no later
than 24 hours after approval. Document downloads use authorized expiring
pre-signed URLs and never expose the private S3 object key to clients.

The website stores the Cognito SDK session in browser `sessionStorage`. This
ends with the browser session but remains accessible to scripts on that origin;
production hosting still requires a strict content security policy and
protection against cross-site scripting. An HttpOnly backend-for-frontend
session is a stronger option if the deployment architecture later permits it.
The control center's shared `web_control_center/auth_manager.js` restores the
Cognito SDK session, sends the ID token to the existing API Gateway audience
(which verifies its signature and claims), coalesces refreshes, retries one 401
after refresh, and preserves the session on a 403. The dashboard stays hidden
until session restoration or sign-in succeeds. Run its isolated session tests with
`node --test web_control_center/auth_manager.test.js` from the project root.

No AWS resources are modified by local development or tests. Live Cognito,
API Gateway, DynamoDB, and S3 behavior should be verified against the existing
deployment. Physical ESP32 behavior requires hardware testing.

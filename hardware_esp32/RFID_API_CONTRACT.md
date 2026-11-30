# DIGIID RFID Reader API Contract

Version 2 defines the local reader boundary between the ESP32 RC522 reader and the authenticated
Flutter app. The reader reports physical card events; it never authenticates a person or authorizes
access to DIGIID data.

## Trust boundary

- The ESP32 and phone communicate over HTTPS on the same local Wi-Fi network.
- Each reader has its own certificate and private key. Flutter pins the SHA-256 certificate
  fingerprint, displayed by the reader over its serial console, before pairing.
- The reader receives no Cognito token and makes no AWS or API Gateway requests.
- The ESP32 holds a local pairing code and issues a random reader token. Flutter stores the token
  and certificate fingerprint in Android secure storage.
- The authenticated app sends a physical scan event to `POST /card/scan`. API Gateway validates
  the Cognito JWT and Lambda derives the user only from verified JWT claims.
- A UID is a lookup value, not proof of identity or card ownership. Mock references are synthetic
  and must never be submitted to AWS.
- Never expose the local reader endpoint to the public internet.

## UID format

Accept colon-separated bytes, space-separated bytes, or contiguous hexadecimal characters. Only
4-byte, 7-byte, and 10-byte UIDs are valid. All application layers normalize to uppercase,
colon-separated bytes. For example, `63:24:cb:f5`, `63 24 CB F5`, and `6324CBF5` become
`63:24:CB:F5`.

## Pairing and authenticated reader requests

`POST /pair` is HTTPS-only and accepts the provisioned pairing code:

```json
{"pairingCode":"<device-local-pairing-code>"}
```

Success returns a random `readerToken`. All other reader endpoints require that token in the
`X-Reader-Token` header. The reader token is not an AWS or backend credential.

## Reader endpoints

All responses use `application/json`, except an empty `204` response from `/events/next`. Errors
include a useful `message`.

### `GET /health`

```json
{
  "status": "OK",
  "device": "DIGIID-ESP32",
  "wifiConnected": true,
  "readerReady": true,
  "paired": true,
  "queueDepth": 0,
  "droppedEvents": 0,
  "ip": "192.168.43.25"
}
```

### `POST /scan/start`

`timeoutSeconds` must be an integer from 1 through 60. Only one scan can be active.

```json
{"timeoutSeconds":30}
```

Success returns `sessionId` and `WAITING_FOR_CARD`. A concurrent scan returns `409/SCAN_BUSY`;
unavailable Wi-Fi or reader health returns `503/READER_UNAVAILABLE`.

### `GET /scan/status?sessionId=<id>`

The client polls the session. A physical scan returns:

```json
{
  "sessionId": "opaque-reader-session",
  "status": "CARD_DETECTED",
  "uid": "63:24:CB:F5",
  "eventId": "reader-generated-hex-id",
  "timestamp": "2026-11-30T00:00:00Z"
}
```

Other statuses are `WAITING_FOR_CARD`, `TIMED_OUT`, and `CANCELLED`. Device time falls back to
an `uptime-ms:<value>` timestamp when NTP is unavailable; AWS uses its own server timestamp for
authorization and audit records.

### `GET /events/next` and `POST /events/ack`

The bounded queue has eight entries. `/events/next` returns the oldest pending event and returns
`204` when empty. A processed event must be acknowledged:

```json
{"eventId":"reader-generated-hex-id"}
```

`/events/ack` removes that event from the queue. Unknown or already acknowledged IDs return 404.
Queue overflow is reported by `droppedEvents` in `/health`.

### `POST /scan/cancel`

```json
{"sessionId":"opaque-reader-session"}
```

Cancellation is idempotent for a known session. An unknown session returns 404.

## Authenticated AWS scan flow

Before polling the reader, Flutter creates a 120-second scan session using its Cognito JWT:

```http
POST /scan-sessions
Authorization: Bearer <Cognito JWT>
Content-Type: application/json
```

After a real hardware event, it submits:

```http
POST /card/scan
Authorization: Bearer <Cognito JWT>
Content-Type: application/json

{
  "uid": "63:24:CB:F5",
  "eventId": "reader-generated-hex-id",
  "sessionId": "<server-issued-scan-session>"
}
```

Lambda validates the JWT, session expiry, event idempotency, UID, card state, and permissions.
It does not accept an owner ID from Flutter or ESP32. Unknown, pending, disabled, revoked, blocked,
or sync-required cards cannot retrieve identity data. A scan can verify the authenticated owner's
pending card; activation remains a separate owner action. `PRIVATE` data is withheld and
`APPROVAL_REQUIRED` data requires matching, unexpired consent.

## Firmware provisioning

Create a unique certificate and private key for each ESP32. For example, with OpenSSL:

```text
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -sha256 -nodes -days 3650 -keyout reader-key.pem -out reader-cert.pem -subj "/CN=DIGIID ESP32 Reader"
```

Copy the Wi-Fi credentials, a high-entropy pairing code, and that device's PEM certificate/key
into an ignored `secrets.h` beside the sketch. Use C++ raw string literals for the PEM macros.
Do not commit `secrets.h`, certificate private keys, Wi-Fi credentials, or pairing codes. The
firmware prints the certificate SHA-256 fingerprint on serial startup; enter that value in the
Flutter pairing screen and verify it against the connected device.

## Mock reader

The mock adapter uses `SYNTHETIC-RFID-...` values and reports `simulated: true`. These values do
not match the backend card UID format. The app must label them as test scans and refuse to send
them to the authenticated retrieval API.

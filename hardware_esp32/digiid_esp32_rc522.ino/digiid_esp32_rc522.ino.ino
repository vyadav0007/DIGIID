#include <WiFi.h>
#include <SPI.h>
#include <MFRC522.h>
#include <ESPmDNS.h>
#include <esp_system.h>
#include <esp_https_server.h>
#include <mbedtls/x509_crt.h>
#include <mbedtls/md.h>
#include <time.h>

#if __has_include("secrets.h")
#include "secrets.h"
#endif

#ifndef DIGIID_WIFI_SSID
#define DIGIID_WIFI_SSID ""
#endif
#ifndef DIGIID_WIFI_PASSWORD
#define DIGIID_WIFI_PASSWORD ""
#endif
#ifndef DIGIID_PAIRING_CODE
#define DIGIID_PAIRING_CODE ""
#endif
#ifndef DIGIID_SERVER_CERT_PEM
#define DIGIID_SERVER_CERT_PEM ""
#endif
#ifndef DIGIID_SERVER_KEY_PEM
#define DIGIID_SERVER_KEY_PEM ""
#endif

#define SS_PIN 5
#define RST_PIN 22
#define SCK_PIN 18
#define MOSI_PIN 23
#define MISO_PIN 19

static const uint8_t EVENT_CAPACITY = 8;
static const uint32_t WIFI_RETRY_INTERVAL_MS = 5000;
static const uint32_t DUPLICATE_GUARD_MS = 1800;
static const size_t MAX_REQUEST_BODY_BYTES = 2048;

struct ScanEvent {
  char eventId[33];
  char uid[31];
  char timestamp[40];
  char sessionId[37];
};

MFRC522 rfid(SS_PIN, RST_PIN);

enum ReaderMethod { READER_GET, READER_POST };
using ReaderHandler = void (*)();

struct ReaderRoute {
  const char *path;
  ReaderMethod method;
  ReaderHandler handler;
  httpd_uri_t registration;
};

class SecureReaderServer {
 public:
  void on(const char *path, ReaderMethod method, ReaderHandler handler) {
    if (routeCount >= sizeof(routes) / sizeof(routes[0])) return;
    routes[routeCount++] = {path, method, handler, {}};
  }

  void collectHeaders(const char *, size_t) {}
  void handleClient() {}

  void begin() {
    if (strlen(DIGIID_SERVER_CERT_PEM) < 100 ||
        strlen(DIGIID_SERVER_KEY_PEM) < 100) {
      Serial.println("HTTPS disabled: configure a per-device certificate and private key in secrets.h.");
      return;
    }

    httpd_ssl_config_t config = HTTPD_SSL_CONFIG_DEFAULT();
    config.port_secure = 443;
    config.servercert = reinterpret_cast<const uint8_t *>(DIGIID_SERVER_CERT_PEM);
    config.servercert_len = strlen(DIGIID_SERVER_CERT_PEM) + 1;
    config.prvtkey_pem = reinterpret_cast<const uint8_t *>(DIGIID_SERVER_KEY_PEM);
    config.prvtkey_len = strlen(DIGIID_SERVER_KEY_PEM) + 1;
    if (httpd_ssl_start(&handle, &config) != ESP_OK) {
      Serial.println("HTTPS server failed to start.");
      return;
    }

    activeServer = this;
    for (size_t index = 0; index < routeCount; index++) {
      ReaderRoute &route = routes[index];
      route.registration.uri = route.path;
      route.registration.method = route.method == READER_GET ? HTTP_GET : HTTP_POST;
      route.registration.handler = dispatch;
      route.registration.user_ctx = &route;
      if (httpd_register_uri_handler(handle, &route.registration) != ESP_OK) {
        Serial.printf("HTTPS route registration failed: %s\n", route.path);
      }
    }
    running = true;
    printCertificateFingerprint();
    Serial.println("Pinned HTTPS reader API started on port 443.");
  }

  String arg(const char *name) {
    if (strcmp(name, "plain") == 0) return requestBody;
    if (currentRequest == nullptr) return "";
    char query[256];
    if (httpd_req_get_url_query_str(currentRequest, query, sizeof(query)) != ESP_OK) {
      return "";
    }
    char value[128];
    if (httpd_query_key_value(query, name, value, sizeof(value)) != ESP_OK) {
      return "";
    }
    return String(value);
  }

  String header(const char *name) {
    if (currentRequest == nullptr) return "";
    const size_t length = httpd_req_get_hdr_value_len(currentRequest, name);
    if (length == 0 || length > 128) return "";
    char value[129];
    if (httpd_req_get_hdr_value_str(currentRequest, name, value, sizeof(value)) != ESP_OK) {
      return "";
    }
    return String(value);
  }

  void send(int statusCode, const char *contentType, const String &content) {
    if (currentRequest == nullptr) return;
    httpd_resp_set_status(currentRequest, statusText(statusCode));
    httpd_resp_set_type(currentRequest, contentType == nullptr ? "text/plain" : contentType);
    httpd_resp_send(currentRequest, content.c_str(), content.length());
  }

 private:
  static const char *statusText(int statusCode) {
    switch (statusCode) {
      case 200: return "200 OK";
      case 204: return "204 No Content";
      case 400: return "400 Bad Request";
      case 401: return "401 Unauthorized";
      case 404: return "404 Not Found";
      case 409: return "409 Conflict";
      case 503: return "503 Service Unavailable";
      default: return "500 Internal Server Error";
    }
  }

  bool readRequestBody(httpd_req_t *request) {
    requestBody = "";
    if (request->content_len > MAX_REQUEST_BODY_BYTES) return false;
    size_t remaining = request->content_len;
    char buffer[256];
    while (remaining > 0) {
      const size_t wanted = remaining < sizeof(buffer) ? remaining : sizeof(buffer);
      const int received = httpd_req_recv(request, buffer, wanted);
      if (received <= 0) return false;
      requestBody.concat(buffer, received);
      remaining -= received;
    }
    return true;
  }

  static esp_err_t dispatch(httpd_req_t *request) {
    ReaderRoute *route = static_cast<ReaderRoute *>(request->user_ctx);
    if (route == nullptr || activeServer == nullptr) return ESP_FAIL;
    SecureReaderServer &server = *activeServer;
    if (!server.readRequestBody(request)) {
      server.currentRequest = request;
      server.send(400, "application/json",
                  "{\"status\":\"ERROR\",\"message\":\"Request body is invalid or too large.\"}");
      server.currentRequest = nullptr;
      return ESP_OK;
    }
    server.currentRequest = request;
    route->handler();
    server.currentRequest = nullptr;
    return ESP_OK;
  }

  void printCertificateFingerprint() {
    mbedtls_x509_crt certificate;
    mbedtls_x509_crt_init(&certificate);
    const int parsed = mbedtls_x509_crt_parse(
        &certificate,
        reinterpret_cast<const unsigned char *>(DIGIID_SERVER_CERT_PEM),
        strlen(DIGIID_SERVER_CERT_PEM) + 1);
    const mbedtls_md_info_t *sha256 = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
    unsigned char digest[32];
    if (parsed == 0 && sha256 != nullptr &&
        mbedtls_md(sha256, certificate.raw.p, certificate.raw.len, digest) == 0) {
      Serial.print("SHA-256 certificate fingerprint: ");
      for (size_t index = 0; index < sizeof(digest); index++) {
        if (index != 0) Serial.print(':');
        if (digest[index] < 16) Serial.print('0');
        Serial.print(digest[index], HEX);
      }
      Serial.println();
    } else {
      Serial.println("Could not calculate the HTTPS certificate fingerprint.");
    }
    mbedtls_x509_crt_free(&certificate);
  }

  static SecureReaderServer *activeServer;
  static const size_t MAX_ROUTES = 10;
  ReaderRoute routes[MAX_ROUTES];
  size_t routeCount = 0;
  httpd_handle_t handle = nullptr;
  httpd_req_t *currentRequest = nullptr;
  String requestBody;
  bool running = false;
};

SecureReaderServer *SecureReaderServer::activeServer = nullptr;
SecureReaderServer server;
ScanEvent events[EVENT_CAPACITY];
uint8_t eventCount = 0;
String readerToken;
String activeSessionId;
String lastCompletedSessionId;
String lastCompletedStatus;
String lastUid;
uint32_t activeSessionDeadline = 0;
uint32_t lastWifiAttempt = 0;
uint32_t lastReadAt = 0;
uint32_t droppedEvents = 0;
uint32_t lastEventAt = 0;
bool paired = false;
bool readerReady = false;
bool mdnsStarted = false;

String makeId(size_t byteCount) {
  uint8_t bytes[16];
  if (byteCount > sizeof(bytes)) byteCount = sizeof(bytes);
  esp_fill_random(bytes, byteCount);
  String result;
  result.reserve(byteCount * 2);
  for (size_t index = 0; index < byteCount; index++) {
    if (bytes[index] < 16) result += '0';
    result += String(bytes[index], HEX);
  }
  result.toUpperCase();
  return result;
}

String jsonField(const String &body, const char *name) {
  const String key = String("\"") + name + "\":";
  int start = body.indexOf(key);
  if (start < 0) return "";
  start += key.length();
  while (start < body.length() && body[start] == ' ') start++;
  if (start >= body.length() || body[start] != '"') return "";
  start++;
  const int end = body.indexOf('"', start);
  return end < 0 ? "" : body.substring(start, end);
}

bool authorized() {
  if (!paired || readerToken.isEmpty() ||
      server.header("X-Reader-Token") != readerToken) {
    server.send(401, "application/json",
                "{\"status\":\"ERROR\",\"errorCode\":\"PAIRING_REQUIRED\",\"message\":\"Pair this app with the reader first.\"}");
    return false;
  }
  return true;
}

String currentTimestamp() {
  const time_t now = time(nullptr);
  if (now < 1700000000) {
    return String("uptime-ms:") + String(millis());
  }
  struct tm timeInfo;
  gmtime_r(&now, &timeInfo);
  char buffer[32];
  strftime(buffer, sizeof(buffer), "%Y-%m-%dT%H:%M:%SZ", &timeInfo);
  return String(buffer);
}

void handleHealth() {
  String json = "{\"status\":\"OK\",\"device\":\"DIGIID-ESP32\",";
  json += "\"wifiConnected\":";
  json += WiFi.status() == WL_CONNECTED ? "true" : "false";
  json += ",\"readerReady\":";
  json += readerReady ? "true" : "false";
  json += ",\"paired\":";
  json += paired ? "true" : "false";
  json += ",\"queueDepth\":";
  json += String(eventCount);
  json += ",\"droppedEvents\":";
  json += String(droppedEvents);
  json += ",\"ip\":\"";
  json += WiFi.status() == WL_CONNECTED ? WiFi.localIP().toString() : "";
  json += "\"}";
  server.send(200, "application/json", json);
}

void handlePair() {
  if (String(DIGIID_PAIRING_CODE).isEmpty()) {
    server.send(503, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"Configure DIGIID_PAIRING_CODE in secrets.h.\"}");
    return;
  }
  const String suppliedCode = jsonField(server.arg("plain"), "pairingCode");
  if (suppliedCode.length() < 16 ||
      suppliedCode != String(DIGIID_PAIRING_CODE)) {
    server.send(401, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"Pairing code was rejected.\"}");
    return;
  }
  readerToken = makeId(16);
  paired = true;
  server.send(200, "application/json",
              String("{\"status\":\"PAIRED\",\"readerToken\":\"") +
                  readerToken + "\"}");
}

void handleScanStart() {
  if (!authorized()) return;
  const String requestBody = server.arg("plain");
  const int timeoutPosition = requestBody.indexOf("\"timeoutSeconds\"");
  const int timeoutSeconds = timeoutPosition < 0
                                 ? 30
                                 : requestBody.substring(requestBody.indexOf(':', timeoutPosition) + 1).toInt();
  if (timeoutSeconds < 1 || timeoutSeconds > 60) {
    server.send(400, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"timeoutSeconds must be from 1 to 60.\"}");
    return;
  }
  if (!readerReady || WiFi.status() != WL_CONNECTED) {
    server.send(503, "application/json",
                "{\"status\":\"ERROR\",\"errorCode\":\"READER_UNAVAILABLE\",\"message\":\"Reader or Wi-Fi is unavailable.\"}");
    return;
  }
  if (!activeSessionId.isEmpty() &&
      static_cast<int32_t>(activeSessionDeadline - millis()) > 0) {
    server.send(409, "application/json",
                "{\"status\":\"ERROR\",\"errorCode\":\"SCAN_BUSY\",\"message\":\"A scan is already active.\"}");
    return;
  }
  activeSessionId = makeId(16);
  activeSessionDeadline = millis() + timeoutSeconds * 1000UL;
  lastCompletedSessionId = "";
  lastCompletedStatus = "";
  server.send(200, "application/json",
              String("{\"sessionId\":\"") + activeSessionId +
                  "\",\"status\":\"WAITING_FOR_CARD\"}");
}

void handleScanStatus() {
  if (!authorized()) return;
  const String requestedSessionId = server.arg("sessionId");
  if (requestedSessionId.isEmpty()) {
    server.send(400, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"sessionId is required.\"}");
    return;
  }
  for (uint8_t index = 0; index < eventCount; index++) {
    if (requestedSessionId == events[index].sessionId) {
      const ScanEvent &event = events[index];
      String json = "{\"sessionId\":\"" + requestedSessionId +
                    "\",\"status\":\"CARD_DETECTED\",\"uid\":\"" +
                    event.uid + "\",\"eventId\":\"" + event.eventId +
                    "\",\"timestamp\":\"" + event.timestamp + "\"}";
      server.send(200, "application/json", json);
      return;
    }
  }
  if (requestedSessionId == activeSessionId) {
    if (static_cast<int32_t>(activeSessionDeadline - millis()) <= 0) {
      lastCompletedSessionId = activeSessionId;
      lastCompletedStatus = "TIMED_OUT";
      activeSessionId = "";
      server.send(200, "application/json",
                  String("{\"sessionId\":\"") + requestedSessionId +
                      "\",\"status\":\"TIMED_OUT\"}");
      return;
    }
    server.send(200, "application/json",
                String("{\"sessionId\":\"") + requestedSessionId +
                    "\",\"status\":\"WAITING_FOR_CARD\"}");
    return;
  }
  if (requestedSessionId == lastCompletedSessionId) {
    server.send(200, "application/json",
                String("{\"sessionId\":\"") + requestedSessionId +
                    "\",\"status\":\"" + lastCompletedStatus + "\"}");
    return;
  }
  server.send(404, "application/json",
              "{\"status\":\"ERROR\",\"errorCode\":\"SESSION_NOT_FOUND\",\"message\":\"Scan session was not found.\"}");
}

void handleScanCancel() {
  if (!authorized()) return;
  const String requestedSessionId = jsonField(server.arg("plain"), "sessionId");
  if (requestedSessionId.isEmpty()) {
    server.send(400, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"sessionId is required.\"}");
    return;
  }
  if (requestedSessionId == activeSessionId) {
    lastCompletedSessionId = activeSessionId;
    lastCompletedStatus = "CANCELLED";
    activeSessionId = "";
  } else if (requestedSessionId != lastCompletedSessionId) {
    server.send(404, "application/json",
                "{\"status\":\"ERROR\",\"errorCode\":\"SESSION_NOT_FOUND\",\"message\":\"Scan session was not found.\"}");
    return;
  }
  server.send(200, "application/json",
              String("{\"sessionId\":\"") + requestedSessionId +
                  "\",\"status\":\"CANCELLED\"}");
}

void handleNextEvent() {
  if (!authorized()) return;
  if (eventCount == 0) {
    server.send(204, "application/json", "");
    return;
  }
  const ScanEvent &event = events[0];
  String json = "{\"eventId\":\"" + String(event.eventId) +
                "\",\"uid\":\"" + String(event.uid) +
                "\",\"timestamp\":\"" + String(event.timestamp) +
                "\",\"sessionId\":\"" + String(event.sessionId) + "\"}";
  server.send(200, "application/json", json);
}

void handleEventAck() {
  if (!authorized()) return;
  const String eventId = jsonField(server.arg("plain"), "eventId");
  if (eventId.isEmpty()) {
    server.send(400, "application/json",
                "{\"status\":\"ERROR\",\"message\":\"eventId is required.\"}");
    return;
  }
  for (uint8_t index = 0; index < eventCount; index++) {
    if (eventId == events[index].eventId) {
      for (uint8_t next = index; next + 1 < eventCount; next++) {
        events[next] = events[next + 1];
      }
      eventCount--;
      server.send(200, "application/json",
                  String("{\"status\":\"ACKNOWLEDGED\",\"eventId\":\"") +
                      eventId + "\"}");
      return;
    }
  }
  server.send(404, "application/json",
              "{\"status\":\"ERROR\",\"errorCode\":\"EVENT_NOT_FOUND\",\"message\":\"Scan event was not found or was already acknowledged.\"}");
}

bool normalizeUid(const MFRC522::Uid &uid, char *output, size_t outputSize) {
  if ((uid.size != 4 && uid.size != 7 && uid.size != 10) ||
      outputSize < static_cast<size_t>(uid.size * 3)) {
    return false;
  }
  size_t position = 0;
  for (uint8_t index = 0; index < uid.size; index++) {
    if (index > 0) output[position++] = ':';
    snprintf(output + position, outputSize - position, "%02X", uid.uidByte[index]);
    position += 2;
  }
  output[position] = '\0';
  return true;
}

void queueScanEvent(const char *uid) {
  if (eventCount >= EVENT_CAPACITY) {
    droppedEvents++;
    Serial.println("Scan queue full; event retained on reader only until space is available.");
    return;
  }
  ScanEvent &event = events[eventCount++];
  makeId(16).toCharArray(event.eventId, sizeof(event.eventId));
  strlcpy(event.uid, uid, sizeof(event.uid));
  currentTimestamp().toCharArray(event.timestamp, sizeof(event.timestamp));
  activeSessionId.toCharArray(event.sessionId, sizeof(event.sessionId));
  lastEventAt = millis();
  Serial.printf("RFID event %s UID %s at %s\n", event.eventId, event.uid, event.timestamp);
}

void handleCard() {
  if (!readerReady || !rfid.PICC_IsNewCardPresent() ||
      !rfid.PICC_ReadCardSerial()) {
    return;
  }

  char uid[31];
  if (!normalizeUid(rfid.uid, uid, sizeof(uid))) {
    Serial.println("Unsupported or malformed RFID UID length.");
    rfid.PICC_HaltA();
    rfid.PCD_StopCrypto1();
    return;
  }

  const uint32_t now = millis();
  const bool duplicate = lastUid == uid &&
                         static_cast<uint32_t>(now - lastReadAt) < DUPLICATE_GUARD_MS;
  if (!duplicate) {
    lastUid = uid;
    lastReadAt = now;
    queueScanEvent(uid);
  }

  rfid.PICC_HaltA();
  rfid.PCD_StopCrypto1();
}

void connectWifi() {
  if (String(DIGIID_WIFI_SSID).isEmpty()) {
    Serial.println("Configure DIGIID_WIFI_SSID in secrets.h.");
    return;
  }
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.begin(DIGIID_WIFI_SSID, DIGIID_WIFI_PASSWORD);
  lastWifiAttempt = millis();
}

void setup() {
  Serial.begin(115200);
  Serial.println("\nDIGIID RFID reader starting.");

  SPI.begin(SCK_PIN, MISO_PIN, MOSI_PIN, SS_PIN);
  rfid.PCD_Init();
  readerReady = rfid.PCD_PerformSelfTest();
  rfid.PCD_Init();
  Serial.println(readerReady ? "RC522 initialized." : "RC522 self-test failed.");

  configTime(0, 0, "pool.ntp.org", "time.google.com");
  connectWifi();

  server.collectHeaders("X-Reader-Token", 1);
  server.on("/health", READER_GET, handleHealth);
  server.on("/pair", READER_POST, handlePair);
  server.on("/scan/start", READER_POST, handleScanStart);
  server.on("/scan/status", READER_GET, handleScanStatus);
  server.on("/scan/cancel", READER_POST, handleScanCancel);
  server.on("/events/next", READER_GET, handleNextEvent);
  server.on("/events/ack", READER_POST, handleEventAck);
  server.on("/", READER_GET, handleHealth);
  server.begin();
  Serial.println("Local reader API started. Pair over the trusted phone hotspot.");
}

void loop() {
  if (WiFi.status() != WL_CONNECTED &&
      static_cast<uint32_t>(millis() - lastWifiAttempt) >= WIFI_RETRY_INTERVAL_MS) {
    WiFi.disconnect();
    WiFi.reconnect();
    lastWifiAttempt = millis();
  }
  if (WiFi.status() == WL_CONNECTED && !mdnsStarted) {
    mdnsStarted = MDNS.begin("digiid-reader");
  } else if (WiFi.status() != WL_CONNECTED && mdnsStarted) {
    MDNS.end();
    mdnsStarted = false;
  }
  if (WiFi.status() == WL_CONNECTED) {
    server.handleClient();
  }
  if (!activeSessionId.isEmpty() &&
      static_cast<int32_t>(activeSessionDeadline - millis()) <= 0) {
    lastCompletedSessionId = activeSessionId;
    lastCompletedStatus = "TIMED_OUT";
    activeSessionId = "";
  }
  handleCard();
}

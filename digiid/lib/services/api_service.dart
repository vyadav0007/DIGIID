import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:digiid/constants/config.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/auth_service.dart';
import 'package:digiid/services/rfid_reader.dart';

class ScanResultModel {
  final String status;
  final String? message;
  final Map<String, dynamic> authorizedIdentity;
  final List<DocumentItem> authorizedDocuments;
  final List<String> approvalRequiredFields;
  final List<String> privateFieldsWithheld;
  final String ownerSub;
  final String scanTimestamp;

  ScanResultModel({
    this.status = 'UNKNOWN',
    this.message,
    required this.authorizedIdentity,
    required this.authorizedDocuments,
    required this.approvalRequiredFields,
    required this.privateFieldsWithheld,
    required this.ownerSub,
    required this.scanTimestamp,
  });

  factory ScanResultModel.fromJson(Map<String, dynamic> json) {
    final docsList = json['authorizedDocuments'] as List? ?? [];
    return ScanResultModel(
      status: json['status']?.toString() ?? 'UNKNOWN',
      message: json['message']?.toString(),
      authorizedIdentity: Map<String, dynamic>.from(
        json['authorizedIdentity'] ?? {},
      ),
      authorizedDocuments: docsList
          .map((d) => DocumentItem.fromJson(d))
          .toList(),
      approvalRequiredFields: List<String>.from(
        json['approvalRequiredFields'] ?? [],
      ),
      privateFieldsWithheld: List<String>.from(
        json['privateFieldsWithheld'] ?? [],
      ),
      ownerSub: json['ownerSub'] ?? '',
      scanTimestamp: json['scanTimestamp'] ?? '',
    );
  }
}

class ApiService {
  static const int maxDocumentSizeBytes = 25 * 1024 * 1024;
  static const Map<String, String> _documentMimeTypes = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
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
  };

  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  final AuthService _auth = AuthService();

  Future<Map<String, String>> _buildHeaders() async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (!await _auth.ensureValidSession()) {
      throw StateError('Sign in is required before accessing DIGIID data.');
    }
    final token = _auth.idToken;
    if (token == null) {
      throw StateError('Cognito session is no longer valid. Sign in again.');
    }
    headers['Authorization'] = 'Bearer $token';
    return headers;
  }

  // 1. PRIMARY SCAN & RETRIEVAL: POST /card/scan
  Future<ScanResultModel> scanCardReference({
    required String cardReference,
  }) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/card/scan'),
      headers: await _buildHeaders(),
      body: jsonEncode({'cardReference': cardReference}),
    );
    if (res.statusCode == 200 ||
        res.statusCode == 404 ||
        res.statusCode == 409) {
      return ScanResultModel.fromJson(jsonDecode(res.body));
    }
    final err = jsonDecode(res.body);
    throw Exception(err['error'] ?? 'Scan failed: ${res.statusCode}');
  }

  Future<String> createScanSession() async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/scan-sessions'),
      headers: await _buildHeaders(),
      body: jsonEncode(const <String, dynamic>{}),
    );
    final data = jsonDecode(res.body);
    if (res.statusCode != 201) {
      throw Exception(
        data['message'] ?? data['error'] ?? 'Could not start scan session.',
      );
    }
    final sessionId = data['sessionId'];
    if (sessionId is! String || sessionId.isEmpty) {
      throw const FormatException('AWS returned an invalid scan session.');
    }
    return sessionId;
  }

  Future<Map<String, dynamic>> getScanSessionResult(String sessionId) async {
    final res = await http.get(
      Uri.parse(
        '${DigiConfig.apiBaseUrl}/scan-sessions/${Uri.encodeComponent(sessionId)}',
      ),
      headers: await _buildHeaders(),
    );
    final data = jsonDecode(res.body);
    if (res.statusCode == 200) return Map<String, dynamic>.from(data);
    throw Exception(
      data['message'] ??
          data['status'] ??
          'Scan session unavailable (${res.statusCode}).',
    );
  }

  Future<ScanResultModel> scanCardUid({
    required String uid,
    required String eventId,
    required String sessionId,
  }) async {
    final normalizedUid = RfidSafety.normalizeUid(uid);
    if (normalizedUid == null) {
      throw ArgumentError(
        'RFID UID must contain 4, 7, or 10 hexadecimal bytes.',
      );
    }
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/card/scan'),
      headers: await _buildHeaders(),
      body: jsonEncode({
        'uid': normalizedUid,
        'eventId': eventId,
        'sessionId': sessionId,
      }),
    );
    final data = jsonDecode(res.body);
    if ([200, 404, 409, 410].contains(res.statusCode)) {
      return ScanResultModel.fromJson(data);
    }
    throw Exception(
      data['error'] ?? data['message'] ?? 'Scan failed (${res.statusCode}).',
    );
  }

  // GET /profile
  Future<UserModel> getProfile() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/profile'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      return UserModel.fromJson(jsonDecode(res.body));
    }
    throw Exception('Failed to fetch profile: ${res.body}');
  }

  // PUT /profile
  Future<UserModel> updateProfile(UserModel model) async {
    final editableFields = <String, String>{
      if (model.name?.trim().isNotEmpty == true) 'name': model.name!.trim(),
      if (model.bloodGroup?.trim().isNotEmpty == true)
        'bloodGroup': model.bloodGroup!.trim(),
      if (model.dateOfBirth?.trim().isNotEmpty == true)
        'dateOfBirth': model.dateOfBirth!.trim(),
      if (model.phone?.trim().isNotEmpty == true) 'phone': model.phone!.trim(),
    };
    if (editableFields.isEmpty) {
      throw ArgumentError('Provide at least one profile field to update.');
    }
    final res = await http.put(
      Uri.parse('${DigiConfig.apiBaseUrl}/profile'),
      headers: await _buildHeaders(),
      body: jsonEncode(editableFields),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to update profile: ${res.body}');
    }
    return UserModel.fromJson(jsonDecode(res.body));
  }

  // GET /cards
  Future<List<RfidCardModel>> getCards() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data['cards'] as List? ?? [];
      return list.map((c) => RfidCardModel.fromJson(c)).toList();
    }
    throw Exception('Failed to fetch cards: ${res.body}');
  }

  // POST /cards/link
  Future<RfidCardModel> linkCard({
    required String cardReference,
    String label = 'Primary Physical Card',
  }) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards/link'),
      headers: await _buildHeaders(),
      body: jsonEncode({'cardReference': cardReference, 'label': label}),
    );
    if (res.statusCode == 200 || res.statusCode == 201) {
      return RfidCardModel.fromJson(jsonDecode(res.body));
    }
    throw Exception('Failed to link card: ${res.body}');
  }

  // POST /cards/register
  Future<RfidCardModel> registerCard({
    required String uid,
    required String label,
  }) async {
    final normalizedUid = RfidSafety.normalizeUid(uid);
    if (normalizedUid == null) {
      throw ArgumentError(
        'RFID UID must contain 4, 7, or 10 hexadecimal bytes.',
      );
    }
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards/register'),
      headers: await _buildHeaders(),
      body: jsonEncode({'uid': normalizedUid, 'label': label.trim()}),
    );
    if (res.statusCode == 201) {
      return RfidCardModel.fromJson(jsonDecode(res.body));
    }
    final data = jsonDecode(res.body);
    throw Exception(
      data['error'] ?? 'Card registration failed (${res.statusCode}).',
    );
  }

  Future<void> verifyCard(String cardId) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards/verify'),
      headers: await _buildHeaders(),
      body: jsonEncode({'cardId': cardId}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to verify card: ${res.body}');
    }
  }

  Future<void> activateCard(String cardId) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards/activate'),
      headers: await _buildHeaders(),
      body: jsonEncode({'cardId': cardId}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to activate card: ${res.body}');
    }
  }

  // POST /cards/unlink
  Future<void> unlinkCard(String cardId) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/cards/unlink'),
      headers: await _buildHeaders(),
      body: jsonEncode({'cardId': cardId}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to unlink card: ${res.body}');
    }
  }

  // GET /documents
  Future<List<DocumentItem>> getDocuments() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/documents'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data['documents'] as List? ?? [];
      return list.map((d) => DocumentItem.fromJson(d)).toList();
    }
    throw Exception('Failed to fetch documents: ${res.body}');
  }

  Future<String> refreshDocumentDownloadUrl(String documentId) async {
    final docs = await getDocuments();
    for (final document in docs) {
      if (document.id == documentId && document.downloadUrl != null) {
        return document.downloadUrl!;
      }
    }
    throw StateError('The authorized document is no longer available.');
  }

  // POST /documents/upload-url + S3 upload
  Future<DocumentItem> uploadDocument({
    required String title,
    required DocumentCategory category,
    required String fileName,
    required Uint8List bytes,
    String privacy = 'PRIVATE',
  }) async {
    if (fileName.trim().isEmpty ||
        fileName.length > 255 ||
        fileName.contains('/') ||
        fileName.contains('\\') ||
        fileName.codeUnits.any((unit) => unit < 32 || unit == 127)) {
      throw ArgumentError(
        'The file name is invalid or longer than 255 characters.',
      );
    }
    if (bytes.isEmpty || bytes.length > maxDocumentSizeBytes) {
      throw ArgumentError('Files must be between 1 byte and 25 MB.');
    }
    if (!const {'PRIVATE', 'PUBLIC', 'APPROVAL_REQUIRED'}.contains(privacy)) {
      throw ArgumentError(
        'Document privacy must be PRIVATE, PUBLIC, or APPROVAL_REQUIRED.',
      );
    }
    final extension = fileName.toLowerCase().split('.').last;
    final contentType = _documentMimeTypes[extension];
    if (contentType == null) {
      throw ArgumentError('This document format is not supported.');
    }
    final urlRes = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/documents/upload-url'),
      headers: await _buildHeaders(),
      body: jsonEncode({
        'title': title,
        'category': category.name,
        'fileName': fileName,
        'fileSizeBytes': bytes.length,
        'contentType': contentType,
        'privacy': privacy,
      }),
    );
    if (urlRes.statusCode != 200) {
      throw Exception('Failed to prepare document upload: ${urlRes.body}');
    }
    final data = jsonDecode(urlRes.body);
    final uploadUrl = data['uploadUrl'] as String;
    final docItem = DocumentItem.fromJson(data['document']);
    try {
      http.Response? s3Res;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          s3Res = await http
              .put(
                Uri.parse(uploadUrl),
                headers: {'Content-Type': contentType},
                body: bytes,
              )
              .timeout(const Duration(minutes: 10));
        } catch (_) {
          if (attempt == 1) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        if (s3Res.statusCode == 200 || s3Res.statusCode == 204) break;
        if (s3Res.statusCode >= 500 && attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        throw Exception(
          'Failed to upload file to S3 vault (${s3Res.statusCode})',
        );
      }
      if (s3Res == null ||
          (s3Res.statusCode != 200 && s3Res.statusCode != 204)) {
        throw StateError('The S3 vault did not confirm the uploaded file.');
      }

      Object? completionError;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final completeRes = await http
              .post(
                Uri.parse('${DigiConfig.apiBaseUrl}/documents/complete'),
                headers: await _buildHeaders(),
                body: jsonEncode({'id': docItem.id}),
              )
              .timeout(const Duration(seconds: 30));
          if (completeRes.statusCode == 200) {
            final completeData = jsonDecode(completeRes.body);
            return DocumentItem.fromJson(completeData['document']);
          }
          completionError = Exception(
            'Failed to confirm document storage: ${completeRes.body}',
          );
          if (completeRes.statusCode < 500) break;
        } catch (error) {
          completionError = error;
          if (attempt == 1) break;
        }
      }
      throw completionError ??
          StateError('The server could not confirm document storage.');
    } catch (error) {
      try {
        final cancelRes = await http
            .post(
              Uri.parse('${DigiConfig.apiBaseUrl}/documents/cancel-upload'),
              headers: await _buildHeaders(),
              body: jsonEncode({'id': docItem.id}),
            )
            .timeout(const Duration(seconds: 30));
        if (cancelRes.statusCode != 200) {
          throw Exception(
            'Pending-upload cleanup was not confirmed (${cancelRes.statusCode}): ${cancelRes.body}',
          );
        }
      } catch (cleanupError) {
        throw Exception(
          'Upload failed: $error. Pending-upload cleanup could not be confirmed: $cleanupError',
        );
      }
      rethrow;
    }
  }

  // POST /documents/delete
  Future<void> deleteDocument(String id) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/documents/delete'),
      headers: await _buildHeaders(),
      body: jsonEncode({'id': id}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to delete document: ${res.body}');
    }
  }

  // GET /access/requests
  Future<List<AccessRequestModel>> getAccessRequests() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/access/requests'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data['requests'] as List? ?? [];
      return list.map((r) => AccessRequestModel.fromJson(r)).toList();
    }
    throw Exception('Failed to fetch access requests: ${res.body}');
  }

  Future<void> requestAccess({
    required String cardReference,
    required List<String> requestedFields,
    required List<String> requestedDocuments,
    required String purpose,
    required int expiresAt,
  }) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/access/request'),
      headers: await _buildHeaders(),
      body: jsonEncode({
        'cardReference': cardReference,
        'requestedFields': requestedFields,
        'requestedDocuments': requestedDocuments,
        'purpose': purpose,
        'expiresAt': expiresAt,
      }),
    );
    if (res.statusCode != 201) {
      throw Exception('Failed to create access request: ${res.body}');
    }
  }

  // POST /access/consent
  Future<void> submitConsent({
    required String requestId,
    required String status,
    required Map<String, bool> approvedFields,
    List<String> approvedDocuments = const [],
  }) async {
    final res = await http.post(
      Uri.parse('${DigiConfig.apiBaseUrl}/access/consent'),
      headers: await _buildHeaders(),
      body: jsonEncode({
        'requestId': requestId,
        'status': status,
        'approvedFields': approvedFields,
        'approvedDocuments': approvedDocuments,
      }),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to submit consent: ${res.body}');
    }
  }

  // GET /permissions
  Future<Map<String, String>> getPermissions() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/permissions'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final perms = data['fieldPermissions'] as Map? ?? {};
      return Map<String, String>.from(perms);
    }
    throw Exception('Failed to fetch permissions: ${res.body}');
  }

  // PUT /permissions
  Future<void> updatePermissions(Map<String, String> fieldPermissions) async {
    final res = await http.put(
      Uri.parse('${DigiConfig.apiBaseUrl}/permissions'),
      headers: await _buildHeaders(),
      body: jsonEncode({'fieldPermissions': fieldPermissions}),
    );
    if (res.statusCode != 200) {
      throw Exception('Failed to update permissions: ${res.body}');
    }
  }

  // GET /access/history
  Future<List<Map<String, dynamic>>> getAccessHistory() async {
    final res = await http.get(
      Uri.parse('${DigiConfig.apiBaseUrl}/access/history'),
      headers: await _buildHeaders(),
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final list = data['history'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception('Failed to fetch access history: ${res.body}');
  }
}

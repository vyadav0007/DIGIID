import 'dart:io';
import 'dart:typed_data';

import 'package:digiid/services/api_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

class LocalFileItem {
  final String fileName;
  final String filePath;
  final int sizeBytes;
  final DateTime modifiedDate;
  final bool isFromAws;

  LocalFileItem({
    required this.fileName,
    required this.filePath,
    required this.sizeBytes,
    required this.modifiedDate,
    this.isFromAws = false,
  });
}

class LocalStorageService {
  static final LocalStorageService _instance = LocalStorageService._internal();
  factory LocalStorageService() => _instance;
  LocalStorageService._internal();

  Future<String> get _localPath async {
    final directory = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${directory.path}/digiid_vault');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    return vaultDir.path;
  }

  // Save authorized AWS document to local device phone storage
  Future<File> saveAuthorizedAwsFile({
    required String fileName,
    required String downloadUrl,
    required String documentId,
  }) async {
    var response = await http.get(Uri.parse(downloadUrl));
    if (response.statusCode == 403) {
      final refreshedUrl = await ApiService().refreshDocumentDownloadUrl(
        documentId,
      );
      response = await http.get(Uri.parse(refreshedUrl));
    }
    if (response.statusCode != 200) {
      throw HttpException(
        'Authorized document download failed (${response.statusCode}).',
      );
    }
    return saveFileBytes(fileName: fileName, bytes: response.bodyBytes);
  }

  Future<File> saveFileBytes({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final safeName = fileName
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll('..', '_')
        .trim();
    if (safeName.isEmpty || safeName == '.') {
      throw ArgumentError('A valid file name is required.');
    }
    final path = await _localPath;
    final file = File('$path${Platform.pathSeparator}$safeName');
    return file.writeAsBytes(bytes);
  }

  // List locally saved vault documents
  Future<List<LocalFileItem>> getLocalVaultFiles() async {
    final path = await _localPath;
    final dir = Directory(path);
    if (!await dir.exists()) return [];

    final files = <LocalFileItem>[];
    await for (final entity in dir.list()) {
      if (entity is File) {
        final stat = await entity.stat();
        files.add(
          LocalFileItem(
            fileName: entity.path.split(Platform.pathSeparator).last,
            filePath: entity.path,
            sizeBytes: stat.size,
            modifiedDate: stat.modified,
            isFromAws: true,
          ),
        );
      }
    }
    return files;
  }

  // Delete local copy
  Future<void> deleteLocalFile(String filePath) async {
    final file = File(filePath);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

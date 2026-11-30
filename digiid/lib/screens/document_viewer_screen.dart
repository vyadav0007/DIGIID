import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:pdfx/pdfx.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/services/local_storage_service.dart';

class DocumentViewerScreen extends StatefulWidget {
  final String title;
  final String fileName;
  final String? documentId;
  final String? remoteUrl;
  final String? localFilePath;
  final Uint8List? localFileBytes;
  final bool isFromAws;

  const DocumentViewerScreen({
    super.key,
    required this.title,
    this.fileName = '',
    this.documentId,
    this.remoteUrl,
    this.localFilePath,
    this.localFileBytes,
    this.isFromAws = true,
  });

  @override
  State<DocumentViewerScreen> createState() => _DocumentViewerScreenState();
}

class _DocumentViewerScreenState extends State<DocumentViewerScreen> {
  Uint8List? _bytes;
  String? _error;
  bool _isLoading = true;
  bool _isSaving = false;
  PdfControllerPinch? _pdfController;

  String get _fileName =>
      widget.fileName.isNotEmpty ? widget.fileName : widget.title;

  String get _extension => _fileName.split('.').last.toLowerCase();
  bool get _isPdf => _extension == 'pdf';
  bool get _isImage => const {'png', 'jpg', 'jpeg'}.contains(_extension);

  @override
  void initState() {
    super.initState();
    _loadDocument();
  }

  Future<void> _loadDocument() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      Uint8List bytes;
      if (widget.localFileBytes != null) {
        bytes = widget.localFileBytes!;
      } else if (widget.localFilePath != null &&
          widget.localFilePath!.isNotEmpty) {
        bytes = await File(widget.localFilePath!).readAsBytes();
      } else {
        var url = widget.remoteUrl;
        if (url == null || url.isEmpty) {
          throw StateError('No authorized document source is available.');
        }
        var response = await http.get(Uri.parse(url));
        if (response.statusCode == 403 && widget.documentId != null) {
          url = await ApiService().refreshDocumentDownloadUrl(widget.documentId!);
          response = await http.get(Uri.parse(url));
        }
        if (response.statusCode != 200) {
          throw HttpException(
            'Document download failed (${response.statusCode}). Retry to request a fresh link.',
          );
        }
        bytes = response.bodyBytes;
      }

      if (!_isPdf && !_isImage) {
        throw FormatException('Unsupported document format: $_extension');
      }
      _pdfController?.dispose();
      if (_isPdf) {
        _pdfController = PdfControllerPinch(
          document: PdfDocument.openData(bytes),
        );
      }
      if (mounted) {
        setState(() {
          _bytes = bytes;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveDocument() async {
    final bytes = _bytes;
    if (bytes == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final file = await LocalStorageService().saveFileBytes(
        fileName: _fileName,
        bytes: bytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved to ${file.path}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _pdfController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 16.sp,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Save authorized document',
            onPressed: _bytes == null || _isSaving ? null : _saveDocument,
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined, color: Colors.white),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: DigiColors.accentCyan),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(24.w),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, color: DigiColors.danger, size: 40),
                        SizedBox(height: 12.h),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        SizedBox(height: 12.h),
                        ElevatedButton(
                          onPressed: _loadDocument,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : _isPdf
                  ? PdfViewPinch(
                      controller: _pdfController!,
                      builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
                        options: const DefaultBuilderOptions(),
                        documentLoaderBuilder: (_) => const Center(
                          child: CircularProgressIndicator(),
                        ),
                        pageLoaderBuilder: (_) => const Center(
                          child: CircularProgressIndicator(),
                        ),
                        errorBuilder: (_, error) => Center(
                          child: Text(
                            error.toString(),
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                      onDocumentError: (error) {
                        if (mounted) setState(() => _error = error.toString());
                      },
                    )
                  : InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 6,
                      child: Center(
                        child: Image.memory(
                          _bytes!,
                          fit: BoxFit.contain,
                          errorBuilder: (_, error, __) => Center(
                            child: Text(
                              'Image could not be displayed: $error',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
    );
  }
}

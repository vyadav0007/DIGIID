import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:file_picker/file_picker.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/widgets/common_widgets.dart';

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _loadingMessage;
  List<DocumentItem> _documents = [];
  DocumentCategory _selectedCategory = DocumentCategory.personal;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadDocuments();
  }

  Future<void> _loadDocuments() async {
    setState(() => _isLoading = true);
    try {
      final list = await _api.getDocuments();
      if (!mounted) return;
      setState(() {
        _documents = list;
        _isLoading = false;
        _loadingMessage = null;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadingMessage = null;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _pickAndUploadDocument() async {
    final titleController = TextEditingController();
    DocumentCategory modalCategory = _selectedCategory;
    String modalPrivacy = 'PRIVATE';
    PlatformFile? pickedFile;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28.0)),
            ),
            padding: EdgeInsets.only(
              left: 24.w,
              right: 24.w,
              top: 24.h,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24.h,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Upload Document to S3 Vault',
                      style: GoogleFonts.roboto(
                        fontSize: 18.sp,
                        fontWeight: FontWeight.w700,
                        color: DigiColors.primaryDark,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                SizedBox(height: 8.h),
                Text(
                  'Documents are stored in your private, server-side encrypted AWS S3 bucket. Access is secured by temporary pre-signed authorization tokens.',
                  style: GoogleFonts.roboto(
                    fontSize: 12.sp,
                    color: DigiColors.textSubtle,
                  ),
                ),
                SizedBox(height: 18.h),

                // Category selector chips
                Wrap(
                  spacing: 8.w,
                  children: DocumentCategory.values.map((cat) {
                    final isSelected = modalCategory == cat;
                    return ChoiceChip(
                      label: Text(cat.name.toUpperCase()),
                      selected: isSelected,
                      selectedColor: DigiColors.primaryDark,
                      labelStyle: TextStyle(
                        color: isSelected
                            ? Colors.white
                            : DigiColors.textSubtle,
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) =>
                          setModalState(() => modalCategory = cat),
                    );
                  }).toList(),
                ),
                SizedBox(height: 16.h),
                DropdownButtonFormField<String>(
                  initialValue: modalPrivacy,
                  decoration: const InputDecoration(
                    labelText: 'DOCUMENT PRIVACY',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'PRIVATE', child: Text('PRIVATE')),
                    DropdownMenuItem(
                      value: 'APPROVAL_REQUIRED',
                      child: Text('APPROVAL REQUIRED'),
                    ),
                    DropdownMenuItem(value: 'PUBLIC', child: Text('PUBLIC')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setModalState(() => modalPrivacy = value);
                    }
                  },
                ),
                SizedBox(height: 16.h),

                DigiInputWidget(
                  controller: titleController,
                  hintText: 'e.g. Immunization Record 2026',
                  labelText: 'DOCUMENT TITLE',
                ),
                SizedBox(height: 16.h),

                // File Selector
                GestureDetector(
                  onTap: () async {
                    final res = await FilePicker.platform.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: [
                        'pdf',
                        'doc',
                        'docx',
                        'xls',
                        'xlsx',
                        'ppt',
                        'pptx',
                        'txt',
                        'csv',
                        'jpg',
                        'jpeg',
                        'png',
                        'webp',
                        'rtf',
                        'odt',
                        'ods',
                        'odp',
                      ],
                      withData: true,
                    );
                    if (res != null && res.files.isNotEmpty) {
                      setModalState(() {
                        pickedFile = res.files.first;
                        if (titleController.text.isEmpty) {
                          titleController.text = pickedFile!.name;
                        }
                      });
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(
                      vertical: 20.h,
                      horizontal: 16.w,
                    ),
                    decoration: BoxDecoration(
                      color: DigiColors.lightGrey,
                      borderRadius: BorderRadius.circular(16.r),
                      border: Border.all(
                        color: pickedFile != null
                            ? DigiColors.success
                            : DigiColors.borderSubtle,
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          pickedFile != null
                              ? Icons.check_circle
                              : Icons.upload_file_outlined,
                          color: pickedFile != null
                              ? DigiColors.success
                              : DigiColors.primaryDark,
                          size: 32,
                        ),
                        SizedBox(height: 6.h),
                        Text(
                          pickedFile != null
                              ? pickedFile!.name
                              : 'Choose a supported document',
                          style: GoogleFonts.roboto(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.sp,
                            color: DigiColors.primaryDark,
                          ),
                        ),
                        Text(
                          pickedFile != null
                              ? '${(pickedFile!.size / 1024).toStringAsFixed(1)} KB'
                              : 'Office, text, PDF, and image formats up to 25 MB',
                          style: GoogleFonts.roboto(
                            fontSize: 11.sp,
                            color: DigiColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 24.h),

                DigiPrimaryButton(
                  text: 'Upload to Private S3 Vault',
                  onPressed: () async {
                    final file = pickedFile;
                    if (file == null || file.bytes == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Choose a supported document before uploading.',
                          ),
                        ),
                      );
                      return;
                    }
                    final title = titleController.text.trim();
                    if (title.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Enter a document title.'),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(ctx);
                    setState(() {
                      _isLoading = true;
                      _loadingMessage =
                          'Uploading document and verifying private vault storage...';
                    });

                    try {
                      await _api.uploadDocument(
                        title: title,
                        category: modalCategory,
                        fileName: file.name,
                        bytes: file.bytes!,
                        privacy: modalPrivacy,
                      );
                      await _loadDocuments();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Document encrypted and stored in private S3 vault',
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      setState(() {
                        _isLoading = false;
                        _loadingMessage = null;
                      });
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Upload failed: $e')),
                        );
                      }
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    titleController.dispose();
  }

  Future<void> _deleteDoc(String docId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: const Text(
          'This will remove the document metadata from DynamoDB and invalidate its S3 references.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: DigiColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await _api.deleteDocument(docId);
        await _loadDocuments();
      } catch (e) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete document: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _documents
        .where((d) => d.category == _selectedCategory)
        .toList();

    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Personal Data Vault',
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 18.sp,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(
              Icons.add_circle_outline,
              color: DigiColors.accentCyan,
            ),
            onPressed: _pickAndUploadDocument,
          ),
        ],
      ),
      body: _isLoading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: DigiColors.accentCyan),
                  if (_loadingMessage != null) ...[
                    SizedBox(height: 16.h),
                    Text(
                      _loadingMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ],
              ),
            )
          : _errorMessage != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _errorMessage!,
                    style: const TextStyle(color: Colors.white),
                  ),
                  TextButton(
                    onPressed: _loadDocuments,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                // Horizontal category bar
                Container(
                  height: 48.h,
                  margin: EdgeInsets.symmetric(vertical: 8.h),
                  child: ListView.separated(
                    padding: EdgeInsets.symmetric(horizontal: 20.w),
                    scrollDirection: Axis.horizontal,
                    itemCount: DocumentCategory.values.length,
                    separatorBuilder: (_, __) => SizedBox(width: 8.w),
                    itemBuilder: (context, idx) {
                      final cat = DocumentCategory.values[idx];
                      final isSel = _selectedCategory == cat;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedCategory = cat),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: EdgeInsets.symmetric(
                            horizontal: 16.w,
                            vertical: 10.h,
                          ),
                          decoration: BoxDecoration(
                            color: isSel
                                ? DigiColors.accentCyan
                                : Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(24.r),
                          ),
                          child: Center(
                            child: Text(
                              cat.name[0].toUpperCase() + cat.name.substring(1),
                              style: GoogleFonts.roboto(
                                color: isSel
                                    ? DigiColors.primaryDark
                                    : Colors.white70,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.sp,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

                // Vault Document List inside White bottom container
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(32.0),
                      ),
                    ),
                    padding: EdgeInsets.all(24.w),
                    child: filtered.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.folder_open_outlined,
                                  color: Colors.black26,
                                  size: 56,
                                ),
                                SizedBox(height: 12.h),
                                Text(
                                  'No ${_selectedCategory.name} records in vault',
                                  style: GoogleFonts.roboto(
                                    fontSize: 16.sp,
                                    fontWeight: FontWeight.w600,
                                    color: DigiColors.primaryDark,
                                  ),
                                ),
                                SizedBox(height: 6.h),
                                Text(
                                  'Upload a PDF or image from your device to the private vault.',
                                  style: GoogleFonts.roboto(
                                    fontSize: 12.sp,
                                    color: DigiColors.textMuted,
                                  ),
                                ),
                                SizedBox(height: 20.h),
                                DigiPrimaryButton(
                                  text: 'Upload First Record',
                                  onPressed: _pickAndUploadDocument,
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => SizedBox(height: 12.h),
                            itemBuilder: (context, idx) {
                              final doc = filtered[idx];
                              return Container(
                                padding: EdgeInsets.all(16.w),
                                decoration: BoxDecoration(
                                  color: DigiColors.lightGrey,
                                  borderRadius: BorderRadius.circular(18.r),
                                  border: Border.all(
                                    color: DigiColors.borderSubtle,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: EdgeInsets.all(12.w),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(
                                          14.r,
                                        ),
                                      ),
                                      child: const Icon(
                                        Icons.description_outlined,
                                        color: DigiColors.primaryDark,
                                      ),
                                    ),
                                    SizedBox(width: 14.w),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            doc.title,
                                            style: GoogleFonts.roboto(
                                              fontSize: 14.sp,
                                              fontWeight: FontWeight.w700,
                                              color: DigiColors.primaryDark,
                                            ),
                                          ),
                                          SizedBox(height: 2.h),
                                          Text(
                                            '${doc.fileName} • ${(doc.fileSizeBytes / 1024).toStringAsFixed(0)} KB • ${doc.privacy}',
                                            style: GoogleFonts.roboto(
                                              fontSize: 11.sp,
                                              color: DigiColors.textSubtle,
                                            ),
                                          ),
                                          SizedBox(height: 4.h),
                                          Row(
                                            children: [
                                              const Icon(
                                                Icons.lock,
                                                size: 12,
                                                color: DigiColors.success,
                                              ),
                                              SizedBox(width: 4.w),
                                              Text(
                                                'AWS SSE-S3 Encrypted',
                                                style: GoogleFonts.roboto(
                                                  fontSize: 10.sp,
                                                  color: DigiColors.success,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: DigiColors.danger,
                                      ),
                                      onPressed: () => _deleteDoc(doc.id),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
    );
  }
}

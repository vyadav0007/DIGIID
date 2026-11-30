import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/api_service.dart';

class SelectiveSharingScreen extends StatefulWidget {
  const SelectiveSharingScreen({super.key});

  @override
  State<SelectiveSharingScreen> createState() => _SelectiveSharingScreenState();
}

class _SelectiveSharingScreenState extends State<SelectiveSharingScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  List<AccessRequestModel> _requests = [];
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadRequests();
  }

  Future<void> _loadRequests() async {
    setState(() => _isLoading = true);
    try {
      final list = await _api.getAccessRequests();
      setState(() {
        _requests = list;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  Future<void> _submitConsentDecision(
    AccessRequestModel req,
    String status,
  ) async {
    setState(() => _isLoading = true);
    try {
      await _api.submitConsent(
        requestId: req.requestId,
        status: status,
        approvedFields: req.approvedFields,
        approvedDocuments: req.approvedDocuments,
      );
      await _loadRequests();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              status == 'APPROVED'
                  ? 'Consent recorded: Partial attributes shared with ${req.organizationName}'
                  : 'Access request successfully rejected',
            ),
          ),
        );
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to submit consent: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
          'Selective Data Sharing',
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 18.sp,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: DigiColors.accentCyan),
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
                    onPressed: _loadRequests,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : Padding(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.h),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: EdgeInsets.all(16.w),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(18.r),
                      border: Border.all(color: Colors.white.withOpacity(0.1)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.lock_person_outlined,
                          color: DigiColors.accentCyan,
                        ),
                        SizedBox(width: 12.w),
                        Expanded(
                          child: Text(
                            'Granular Privacy Control: You decide which individual fields to share. Organizations never receive raw access to your entire vault.',
                            style: GoogleFonts.roboto(
                              color: Colors.white.withOpacity(0.8),
                              fontSize: 12.sp,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 20.h),

                  Text(
                    'Incoming Access Requests',
                    style: GoogleFonts.roboto(
                      color: Colors.white,
                      fontSize: 16.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 12.h),

                  Expanded(
                    child: _requests.isEmpty
                        ? Center(
                            child: Text(
                              'No pending access requests',
                              style: GoogleFonts.roboto(color: Colors.white60),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _requests.length,
                            separatorBuilder: (_, __) => SizedBox(height: 16.h),
                            itemBuilder: (context, idx) {
                              final req = _requests[idx];
                              final isPending = req.status == 'PENDING';

                              return Container(
                                padding: EdgeInsets.all(18.w),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(22.r),
                                  boxShadow: const [DigiColors.softShadow],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 18.r,
                                              backgroundColor:
                                                  DigiColors.primaryDark,
                                              child: const Icon(
                                                Icons.local_hospital,
                                                color: Colors.white,
                                                size: 18,
                                              ),
                                            ),
                                            SizedBox(width: 10.w),
                                            Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  req.organizationName,
                                                  style: GoogleFonts.roboto(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14.sp,
                                                    color:
                                                        DigiColors.primaryDark,
                                                  ),
                                                ),
                                                Text(
                                                  'Verified requester',
                                                  style: GoogleFonts.roboto(
                                                    fontSize: 11.sp,
                                                    color: DigiColors.textMuted,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                        Container(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 10.w,
                                            vertical: 4.h,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isPending
                                                ? DigiColors.warning
                                                      .withOpacity(0.15)
                                                : req.status == 'APPROVED'
                                                ? DigiColors.success
                                                      .withOpacity(0.15)
                                                : DigiColors.danger.withOpacity(
                                                    0.15,
                                                  ),
                                            borderRadius: BorderRadius.circular(
                                              10.r,
                                            ),
                                          ),
                                          child: Text(
                                            req.status,
                                            style: GoogleFonts.roboto(
                                              color: isPending
                                                  ? DigiColors.warning
                                                  : req.status == 'APPROVED'
                                                  ? DigiColors.success
                                                  : DigiColors.danger,
                                              fontSize: 10.sp,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    SizedBox(height: 12.h),

                                    Text(
                                      'Purpose: ${req.purpose}',
                                      style: GoogleFonts.roboto(
                                        fontSize: 12.sp,
                                        color: DigiColors.textSubtle,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    SizedBox(height: 14.h),
                                    if (req.expiresAt.isNotEmpty)
                                      Text(
                                        'Expires: ${DateTime.fromMillisecondsSinceEpoch((int.tryParse(req.expiresAt) ?? 0) * 1000).toLocal()}',
                                        style: GoogleFonts.roboto(
                                          fontSize: 11.sp,
                                          color: DigiColors.textMuted,
                                        ),
                                      ),
                                    const Divider(height: 1),
                                    SizedBox(height: 12.h),

                                    Text(
                                      'Requested Information Fields:',
                                      style: GoogleFonts.roboto(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12.sp,
                                        color: DigiColors.primaryDark,
                                      ),
                                    ),
                                    SizedBox(height: 8.h),

                                    // Granular Toggle Switches
                                    Column(
                                      children: req.requestedFields.map((
                                        field,
                                      ) {
                                        final isApproved =
                                            req.approvedFields[field] ?? false;
                                        return Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 4.h,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                field,
                                                style: GoogleFonts.roboto(
                                                  fontSize: 13.sp,
                                                  color: DigiColors.primaryDark,
                                                ),
                                              ),
                                              Switch.adaptive(
                                                value: isApproved,
                                                activeColor:
                                                    DigiColors.accentCyan,
                                                onChanged: isPending
                                                    ? (val) {
                                                        setState(() {
                                                          req.approvedFields[field] =
                                                              val;
                                                        });
                                                      }
                                                    : null,
                                              ),
                                            ],
                                          ),
                                        );
                                      }).toList(),
                                    ),

                                    if (req.requestedDocuments.isNotEmpty) ...[
                                      SizedBox(height: 12.h),
                                      Text(
                                        'Requested Documents:',
                                        style: GoogleFonts.roboto(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.sp,
                                          color: DigiColors.primaryDark,
                                        ),
                                      ),
                                      for (final documentId
                                          in req.requestedDocuments)
                                        CheckboxListTile(
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          title: Text(
                                            documentId,
                                            style: GoogleFonts.roboto(
                                              fontSize: 11.sp,
                                            ),
                                          ),
                                          value: req.approvedDocuments.contains(
                                            documentId,
                                          ),
                                          onChanged: isPending
                                              ? (approved) {
                                                  setState(() {
                                                    if (approved == true) {
                                                      req.approvedDocuments.add(
                                                        documentId,
                                                      );
                                                    } else {
                                                      req.approvedDocuments
                                                          .remove(documentId);
                                                    }
                                                  });
                                                }
                                              : null,
                                        ),
                                    ],

                                    if (isPending) ...[
                                      SizedBox(height: 16.h),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: OutlinedButton(
                                              style: OutlinedButton.styleFrom(
                                                side: const BorderSide(
                                                  color: DigiColors.danger,
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        24.r,
                                                      ),
                                                ),
                                                padding: EdgeInsets.symmetric(
                                                  vertical: 12.h,
                                                ),
                                              ),
                                              onPressed: () =>
                                                  _submitConsentDecision(
                                                    req,
                                                    'REJECTED',
                                                  ),
                                              child: Text(
                                                'Reject All',
                                                style: GoogleFonts.roboto(
                                                  color: DigiColors.danger,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13.sp,
                                                ),
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: 12.w),
                                          Expanded(
                                            child: ElevatedButton(
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    DigiColors.primaryDark,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        24.r,
                                                      ),
                                                ),
                                                padding: EdgeInsets.symmetric(
                                                  vertical: 12.h,
                                                ),
                                              ),
                                              onPressed: () =>
                                                  _submitConsentDecision(
                                                    req,
                                                    'APPROVED',
                                                  ),
                                              child: Text(
                                                'Approve Selected',
                                                style: GoogleFonts.roboto(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13.sp,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
    );
  }
}

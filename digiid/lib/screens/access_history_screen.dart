import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/services/api_service.dart';

class AccessHistoryScreen extends StatefulWidget {
  const AccessHistoryScreen({super.key});

  @override
  State<AccessHistoryScreen> createState() => _AccessHistoryScreenState();
}

class _AccessHistoryScreenState extends State<AccessHistoryScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final list = await _api.getAccessHistory();
      if (!mounted) return;
      setState(() {
        _history = list;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _isLoading = false;
      });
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
          'Access Audit History',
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
          : _error != null
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(24.w),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Could not load access history.\n$_error',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.roboto(color: Colors.white70),
                    ),
                    SizedBox(height: 16.h),
                    ElevatedButton(
                      onPressed: _loadHistory,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : Padding(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.h),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Access History',
                    style: GoogleFonts.roboto(
                      color: Colors.white70,
                      fontSize: 13.sp,
                    ),
                  ),
                  SizedBox(height: 12.h),
                  Expanded(
                    child: _history.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.history_toggle_off,
                                  color: Colors.white30,
                                  size: 48,
                                ),
                                SizedBox(height: 12.h),
                                Text(
                                  'No Access Records Yet',
                                  style: GoogleFonts.roboto(
                                    color: Colors.white70,
                                    fontSize: 14.sp,
                                  ),
                                ),
                                SizedBox(height: 4.h),
                                Text(
                                  'When you approve or reject data sharing requests, the decisions are logged here.',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.roboto(
                                    color: Colors.white38,
                                    fontSize: 11.sp,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _history.length,
                            separatorBuilder: (_, __) => SizedBox(height: 12.h),
                            itemBuilder: (context, idx) {
                              final log = _history[idx];
                              final isApproved = log['status'] == 'APPROVED';
                              final shared = List<String>.from(
                                log['sharedFields'] ??
                                    log['accessedFields'] ??
                                    [],
                              );

                              return Container(
                                padding: EdgeInsets.all(16.w),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18.r),
                                  boxShadow: const [DigiColors.softShadow],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          log['requesterName'] ??
                                              'Verified requester',
                                          style: GoogleFonts.roboto(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14.sp,
                                            color: DigiColors.primaryDark,
                                          ),
                                        ),
                                        Container(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 8.w,
                                            vertical: 3.h,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isApproved
                                                ? DigiColors.success.withValues(
                                                    alpha: 0.12,
                                                  )
                                                : DigiColors.danger.withValues(
                                                    alpha: 0.12,
                                                  ),
                                            borderRadius: BorderRadius.circular(
                                              8.r,
                                            ),
                                          ),
                                          child: Text(
                                            log['status'] ?? 'RESOLVED',
                                            style: GoogleFonts.roboto(
                                              color: isApproved
                                                  ? DigiColors.success
                                                  : DigiColors.danger,
                                              fontSize: 10.sp,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    SizedBox(height: 6.h),
                                    Text(
                                      'Purpose: ${log['purpose'] ?? 'Verification'}',
                                      style: GoogleFonts.roboto(
                                        fontSize: 12.sp,
                                        color: DigiColors.textSubtle,
                                      ),
                                    ),
                                    if (shared.isNotEmpty) ...[
                                      SizedBox(height: 8.h),
                                      Wrap(
                                        spacing: 6.w,
                                        children: shared.map((f) {
                                          return Chip(
                                            materialTapTargetSize:
                                                MaterialTapTargetSize
                                                    .shrinkWrap,
                                            padding: EdgeInsets.zero,
                                            visualDensity:
                                                VisualDensity.compact,
                                            label: Text(
                                              f,
                                              style: TextStyle(fontSize: 10.sp),
                                            ),
                                            backgroundColor:
                                                DigiColors.lightGrey,
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                    SizedBox(height: 8.h),
                                    Text(
                                      log['timestamp'] ?? '',
                                      style: GoogleFonts.robotoMono(
                                        fontSize: 10.sp,
                                        color: DigiColors.textMuted,
                                      ),
                                    ),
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

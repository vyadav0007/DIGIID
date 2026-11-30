import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/screens/digital_id_screen.dart';
import 'package:digiid/screens/card_management_screen.dart';
import 'package:digiid/screens/vault_screen.dart';
import 'package:digiid/screens/selective_sharing_screen.dart';
import 'package:digiid/screens/access_history_screen.dart';
import 'package:digiid/screens/settings_screen.dart';

class HomeDashboard extends StatefulWidget {
  const HomeDashboard({super.key});

  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  UserModel? _profile;
  List<RfidCardModel> _cards = [];
  List<DocumentItem> _documents = [];
  List<AccessRequestModel> _requests = [];

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    setState(() => _isLoading = true);
    try {
      final p = await _api.getProfile();
      final c = await _api.getCards();
      final d = await _api.getDocuments();
      final r = await _api.getAccessRequests();
      if (mounted) {
        setState(() {
          _profile = p;
          _cards = c;
          _documents = d;
          _requests = r;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _requests.where((r) => r.status == 'PENDING').length;
    final isLinked =
        _cards.any((c) => c.status == 'ACTIVE') ||
        (_profile?.isCardLinked ?? false);

    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      body: SafeArea(
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: DigiColors.accentCyan),
              )
            : RefreshIndicator(
                onRefresh: _loadDashboardData,
                color: DigiColors.accentCyan,
                child: CustomScrollView(
                  slivers: [
                    // Top Dark Header matching reference HomePageOne
                    SliverToBoxAdapter(
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 24.w,
                          vertical: 16.h,
                        ),
                        color: DigiColors.primaryDark,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Top Bar
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.fingerprint_rounded,
                                      color: DigiColors.accentCyan,
                                      size: 26.sp,
                                    ),
                                    SizedBox(width: 8.w),
                                    Text(
                                      'DIGIID',
                                      style: GoogleFonts.roboto(
                                        color: Colors.white,
                                        fontSize: 18.sp,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 2.0,
                                      ),
                                    ),
                                  ],
                                ),
                                GestureDetector(
                                  onTap: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const SettingsScreen(),
                                      ),
                                    ).then((_) => _loadDashboardData());
                                  },
                                  child: CircleAvatar(
                                    radius: 20.r,
                                    backgroundColor: Colors.white.withOpacity(
                                      0.1,
                                    ),
                                    child: const Icon(
                                      Icons.person,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 20.h),

                            // Greeting
                            Text(
                              'Hello, ${_profile?.name?.split(' ').first ?? 'Citizen'}',
                              style: GoogleFonts.roboto(
                                color: Colors.white.withOpacity(0.75),
                                fontSize: 16.sp,
                              ),
                            ),
                            SizedBox(height: 4.h),
                            Text(
                              'Digital Identity Control Center',
                              style: GoogleFonts.roboto(
                                color: Colors.white,
                                fontSize: 24.sp,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 16.h),

                            // Identity Status Card
                            Container(
                              padding: EdgeInsets.all(16.w),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.06),
                                borderRadius: BorderRadius.circular(20.r),
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.1),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 48.w,
                                    height: 48.w,
                                    decoration: BoxDecoration(
                                      color: isLinked
                                          ? DigiColors.accentCyan.withOpacity(
                                              0.15,
                                            )
                                          : DigiColors.warning.withOpacity(
                                              0.15,
                                            ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      isLinked
                                          ? Icons.nfc
                                          : Icons.credit_card_off_outlined,
                                      color: isLinked
                                          ? DigiColors.accentCyan
                                          : DigiColors.warning,
                                      size: 24.sp,
                                    ),
                                  ),
                                  SizedBox(width: 14.w),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _profile?.digiId ?? '—',
                                          style: GoogleFonts.roboto(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15.sp,
                                            letterSpacing: 1.1,
                                          ),
                                        ),
                                        SizedBox(height: 2.h),
                                        Text(
                                          isLinked
                                              ? 'Physical RFID Card Linked & Active'
                                              : 'No Physical RFID Card Linked',
                                          style: GoogleFonts.roboto(
                                            color: isLinked
                                                ? DigiColors.accentCyan
                                                : DigiColors.warning,
                                            fontSize: 12.sp,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.arrow_forward_ios,
                                      color: Colors.white70,
                                      size: 16,
                                    ),
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const DigitalIdScreen(),
                                        ),
                                      ).then((_) => _loadDashboardData());
                                    },
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: 12.h),
                          ],
                        ),
                      ),
                    ),

                    // Main White Body Container (styled like reference HomePageOne option cards)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Container(
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(32.0),
                            topRight: Radius.circular(32.0),
                          ),
                          boxShadow: [DigiColors.softShadow],
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: 24.w,
                          vertical: 24.h,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Pending Requests Alert Banner
                            if (pendingCount > 0) ...[
                              GestureDetector(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const SelectiveSharingScreen(),
                                    ),
                                  ).then((_) => _loadDashboardData());
                                },
                                child: Container(
                                  padding: EdgeInsets.all(14.w),
                                  margin: EdgeInsets.only(bottom: 20.h),
                                  decoration: BoxDecoration(
                                    color: DigiColors.accentCyan.withOpacity(
                                      0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(16.r),
                                    border: Border.all(
                                      color: DigiColors.accentCyan.withOpacity(
                                        0.4,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.notifications_active,
                                        color: DigiColors.accentCyan,
                                      ),
                                      SizedBox(width: 12.w),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '$pendingCount Access Request Pending',
                                              style: GoogleFonts.roboto(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14.sp,
                                                color: DigiColors.primaryDark,
                                              ),
                                            ),
                                            Text(
                                              'Review requested credentials & decide consent',
                                              style: GoogleFonts.roboto(
                                                fontSize: 12.sp,
                                                color: DigiColors.textSubtle,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.arrow_forward_ios,
                                        size: 14,
                                        color: DigiColors.primaryDark,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],

                            // Quick Actions Grid Title
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Identity & Vault Services',
                                  style: GoogleFonts.roboto(
                                    fontSize: 18.sp,
                                    fontWeight: FontWeight.w700,
                                    color: DigiColors.primaryDark,
                                  ),
                                ),
                                Text(
                                  '${_documents.length} Docs in S3',
                                  style: GoogleFonts.roboto(
                                    fontSize: 12.sp,
                                    color: DigiColors.textMuted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 16.h),

                            // Grid of Actions
                            Row(
                              children: [
                                Expanded(
                                  child: _buildServiceCard(
                                    title: 'My Digital ID',
                                    subtitle: 'Identity passport & QR',
                                    icon: Icons.qr_code_2_rounded,
                                    badge: 'VERIFIED',
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const DigitalIdScreen(),
                                        ),
                                      ).then((_) => _loadDashboardData());
                                    },
                                  ),
                                ),
                                SizedBox(width: 14.w),
                                Expanded(
                                  child: _buildServiceCard(
                                    title: 'Data Vault',
                                    subtitle:
                                        '${_documents.length} Encrypted Docs',
                                    icon: Icons.shield_outlined,
                                    badge: 'AWS S3',
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => const VaultScreen(),
                                        ),
                                      ).then((_) => _loadDashboardData());
                                    },
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 14.h),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildServiceCard(
                                    title: 'RFID / NFC Card',
                                    subtitle: isLinked
                                        ? 'Linked & Active'
                                        : 'Pair physical card',
                                    icon: Icons.nfc_outlined,
                                    badge: isLinked ? 'PAIRED' : 'UNPAIRED',
                                    badgeColor: isLinked
                                        ? DigiColors.success
                                        : DigiColors.warning,
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const CardManagementScreen(),
                                        ),
                                      ).then((_) => _loadDashboardData());
                                    },
                                  ),
                                ),
                                SizedBox(width: 14.w),
                                Expanded(
                                  child: _buildServiceCard(
                                    title: 'Selective Sharing',
                                    subtitle: '$pendingCount pending action',
                                    icon: Icons.verified_user_outlined,
                                    badge: 'CONSENT',
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const SelectiveSharingScreen(),
                                        ),
                                      ).then((_) => _loadDashboardData());
                                    },
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 14.h),
                            _buildFullWidthCard(
                              title: 'Access Audit History',
                              subtitle:
                                  'Review previous organizational sharing approvals',
                              icon: Icons.history_rounded,
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const AccessHistoryScreen(),
                                  ),
                                );
                              },
                            ),

                            const Spacer(),
                            SizedBox(height: 20.h),
                            Center(
                              child: Text(
                                'AWS Cloud Backend • ap-southeast-2 • Zero Knowledge S3 Storage',
                                style: GoogleFonts.roboto(
                                  color: DigiColors.textMuted,
                                  fontSize: 11.sp,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildServiceCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required String badge,
    Color badgeColor = DigiColors.accentCyan,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 150.h,
        padding: EdgeInsets.all(16.w),
        decoration: BoxDecoration(
          color: DigiColors.lightGrey,
          borderRadius: BorderRadius.circular(20.r),
          border: Border.all(color: DigiColors.borderSubtle, width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: EdgeInsets.all(8.w),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.04),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                  child: Icon(icon, color: DigiColors.primaryDark, size: 22.sp),
                ),
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.h),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8.r),
                  ),
                  child: Text(
                    badge,
                    style: GoogleFonts.roboto(
                      color: badgeColor,
                      fontSize: 10.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.roboto(
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w700,
                    color: DigiColors.primaryDark,
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  subtitle,
                  style: GoogleFonts.roboto(
                    fontSize: 11.sp,
                    color: DigiColors.textSubtle,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFullWidthCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(16.w),
        decoration: BoxDecoration(
          color: DigiColors.lightGrey,
          borderRadius: BorderRadius.circular(20.r),
          border: Border.all(color: DigiColors.borderSubtle, width: 0.8),
        ),
        child: Row(
          children: [
            Container(
              padding: EdgeInsets.all(10.w),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: DigiColors.primaryDark, size: 22.sp),
            ),
            SizedBox(width: 14.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.roboto(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w700,
                      color: DigiColors.primaryDark,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.roboto(
                      fontSize: 11.sp,
                      color: DigiColors.textSubtle,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios,
              size: 14,
              color: DigiColors.primaryDark,
            ),
          ],
        ),
      ),
    );
  }
}

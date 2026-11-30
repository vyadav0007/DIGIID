import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/widgets/common_widgets.dart';

class DigitalIdScreen extends StatefulWidget {
  const DigitalIdScreen({super.key});

  @override
  State<DigitalIdScreen> createState() => _DigitalIdScreenState();
}

class _DigitalIdScreenState extends State<DigitalIdScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  UserModel? _profile;
  bool _isEditing = false;
  String? _errorMessage;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _bloodGroupController = TextEditingController();
  final TextEditingController _dobController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() => _isLoading = true);
    try {
      final p = await _api.getProfile();
      if (!mounted) return;
      setState(() {
        _profile = p;
        _nameController.text = p.name ?? '';
        _bloodGroupController.text = p.bloodGroup ?? '';
        _dobController.text = p.dateOfBirth ?? '';
        _phoneController.text = p.phone ?? '';
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _saveProfile() async {
    if (_profile == null) return;
    setState(() => _isLoading = true);
    final updated = UserModel(
      sub: _profile!.sub,
      email: _profile!.email,
      name: _nameController.text.trim(),
      digiId: _profile!.digiId,
      bloodGroup: _bloodGroupController.text.trim(),
      dateOfBirth: _dobController.text.trim(),
      phone: _phoneController.text.trim(),
      isCardLinked: _profile!.isCardLinked,
    );
    try {
      final persisted = await _api.updateProfile(updated);
      if (!mounted) return;
      setState(() {
        _profile = persisted;
        _nameController.text = persisted.name ?? '';
        _bloodGroupController.text = persisted.bloodGroup ?? '';
        _dobController.text = persisted.dateOfBirth ?? '';
        _phoneController.text = persisted.phone ?? '';
        _isEditing = false;
        _isLoading = false;
        _errorMessage = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Identity profile updated in DynamoDB')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to update: $e')));
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bloodGroupController.dispose();
    _dobController.dispose();
    _phoneController.dispose();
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
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'My Digital ID',
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 18.sp,
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _isEditing ? Icons.close : Icons.edit_outlined,
              color: Colors.white,
            ),
            onPressed: () => setState(() => _isEditing = !_isEditing),
          ),
        ],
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
                    onPressed: _loadProfile,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          : SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.h),
              child: Column(
                children: [
                  // Digital ID Card representation
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(22.w),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E2A2D), Color(0xFF121A1C)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24.r),
                      border: Border.all(
                        color: DigiColors.accentCyan.withOpacity(0.35),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: DigiColors.accentCyan.withOpacity(0.15),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.fingerprint_rounded,
                                  color: DigiColors.accentCyan,
                                  size: 26,
                                ),
                                SizedBox(width: 8.w),
                                Text(
                                  'DIGIID PASSPORT',
                                  style: GoogleFonts.roboto(
                                    color: Colors.white,
                                    fontSize: 14.sp,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 2.0,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 10.w,
                                vertical: 4.h,
                              ),
                              decoration: BoxDecoration(
                                color: DigiColors.accentCyan.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(12.r),
                              ),
                              child: Text(
                                'PROFILE',
                                style: GoogleFonts.roboto(
                                  color: DigiColors.accentCyan,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11.sp,
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 24.h),

                        if (_profile?.digiId?.isNotEmpty == true)
                          Center(
                            child: Container(
                              padding: EdgeInsets.all(12.w),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16.r),
                              ),
                              child: QrImageView(
                                data: _profile!.digiId!,
                                version: QrVersions.auto,
                                size: 130.w,
                              ),
                            ),
                          )
                        else
                          Center(
                            child: Text(
                              'No digital ID has been assigned',
                              style: GoogleFonts.roboto(color: Colors.white70),
                            ),
                          ),
                        SizedBox(height: 18.h),

                        Center(
                          child: Text(
                            _profile?.digiId ?? '—',
                            style: GoogleFonts.robotoMono(
                              color: Colors.white,
                              fontSize: 16.sp,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2.2,
                            ),
                          ),
                        ),
                        SizedBox(height: 4.h),
                        Center(
                          child: Text(
                            'Decentralized Reference Identifier',
                            style: GoogleFonts.roboto(
                              color: Colors.white.withOpacity(0.55),
                              fontSize: 11.sp,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 20.h),

                  // Profile Details Card
                  Container(
                    padding: EdgeInsets.all(20.w),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24.r),
                      boxShadow: const [DigiColors.softShadow],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Citizen Information',
                          style: GoogleFonts.roboto(
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w700,
                            color: DigiColors.primaryDark,
                          ),
                        ),
                        SizedBox(height: 16.h),
                        if (_isEditing) ...[
                          DigiInputWidget(
                            controller: _nameController,
                            hintText: 'Full Name',
                            labelText: 'NAME',
                          ),
                          SizedBox(height: 12.h),
                          DigiInputWidget(
                            controller: _bloodGroupController,
                            hintText: 'Blood Group',
                            labelText: 'BLOOD GROUP',
                          ),
                          SizedBox(height: 12.h),
                          DigiInputWidget(
                            controller: _dobController,
                            hintText: 'YYYY-MM-DD',
                            labelText: 'DATE OF BIRTH',
                          ),
                          SizedBox(height: 12.h),
                          DigiInputWidget(
                            controller: _phoneController,
                            hintText: 'Contact Phone',
                            labelText: 'PHONE',
                          ),
                          SizedBox(height: 20.h),
                          DigiPrimaryButton(
                            text: 'Save Changes',
                            onPressed: _saveProfile,
                          ),
                        ] else ...[
                          _buildDetailRow('Full Name', _profile?.name ?? ''),
                          _buildDetailRow(
                            'Email Address',
                            _profile?.email ?? '',
                          ),
                          _buildDetailRow(
                            'Blood Group',
                            _profile?.bloodGroup ?? '',
                          ),
                          _buildDetailRow(
                            'Date of Birth',
                            _profile?.dateOfBirth ?? '',
                          ),
                          _buildDetailRow(
                            'Contact Phone',
                            _profile?.phone ?? '',
                          ),
                          _buildDetailRow(
                            'RFID Status',
                            _profile?.isCardLinked == true
                                ? 'Linked & Active'
                                : 'Unlinked',
                            valueColor: _profile?.isCardLinked == true
                                ? DigiColors.success
                                : DigiColors.warning,
                          ),
                        ],
                      ],
                    ),
                  ),

                  SizedBox(height: 20.h),
                  Container(
                    padding: EdgeInsets.all(14.w),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(16.r),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline,
                          color: Colors.white70,
                          size: 20,
                        ),
                        SizedBox(width: 12.w),
                        Expanded(
                          child: Text(
                            'Notice: DIGIID is a personal digital identity and vault framework. It does not replace sovereign, state, or government legal IDs.',
                            style: GoogleFonts.roboto(
                              color: Colors.white70,
                              fontSize: 11.sp,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 8.h),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.roboto(
              fontSize: 13.sp,
              color: DigiColors.textSubtle,
            ),
          ),
          Text(
            value,
            style: GoogleFonts.roboto(
              fontSize: 13.sp,
              fontWeight: FontWeight.w600,
              color: valueColor ?? DigiColors.primaryDark,
            ),
          ),
        ],
      ),
    );
  }
}

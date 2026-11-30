import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/constants/config.dart';
import 'package:digiid/services/auth_service.dart';
import 'package:digiid/screens/auth_screen.dart';
import 'package:digiid/screens/card_management_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = AuthService();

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
          'Settings & Security',
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 18.sp,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.h),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // User header
            Container(
              padding: EdgeInsets.all(18.w),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(20.r),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24.r,
                    backgroundColor: DigiColors.accentCyan.withOpacity(0.2),
                    child: const Icon(Icons.person, color: DigiColors.accentCyan),
                  ),
                  SizedBox(width: 14.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          auth.currentUserEmail ?? 'Not signed in',
                          style: GoogleFonts.roboto(
                            color: Colors.white,
                            fontSize: 14.sp,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 2.h),
                        Text(
                          'Amazon Cognito User Pool Authenticated',
                          style: GoogleFonts.roboto(
                            color: DigiColors.accentCyan,
                            fontSize: 11.sp,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 24.h),

            // Settings section
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22.r),
                boxShadow: const [DigiColors.softShadow],
              ),
              child: Column(
                children: [
                  _buildSettingTile(
                    icon: Icons.nfc_outlined,
                    title: 'Linked RFID/NFC Cards',
                    subtitle: 'Manage physical cards paired with this identity',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CardManagementScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1),
                  _buildSettingTile(
                    icon: Icons.security_outlined,
                    title: 'AWS Cloud Infrastructure',
                    subtitle: 'Region: ${DigiConfig.region} • S3 Private Vault',
                    onTap: () {
                      showAboutDialog(
                        context: context,
                        applicationName: 'DIGIID',
                        applicationVersion: '1.0.0 (AWS Prototype)',
                        children: [
                          Text('Cognito Pool: ${DigiConfig.userPoolId}'),
                          Text('API Gateway: ${DigiConfig.apiBaseUrl}'),
                          Text('S3 Storage: ${DigiConfig.s3Bucket}'),
                        ],
                      );
                    },
                  ),
                  const Divider(height: 1),
                  _buildSettingTile(
                    icon: Icons.privacy_tip_outlined,
                    title: 'Privacy & Sharing Policy',
                    subtitle: 'View consent terms & data isolation rules',
                    onTap: () {},
                  ),
                  const Divider(height: 1),
                  _buildSettingTile(
                    icon: Icons.logout,
                    title: 'Sign Out',
                    subtitle: 'Terminate session and clear local keys',
                    titleColor: DigiColors.danger,
                    onTap: () async {
                      await auth.signOut();
                      if (context.mounted) {
                        Navigator.pushAndRemoveUntil(
                          context,
                          MaterialPageRoute(builder: (_) => const AuthScreen()),
                          (route) => false,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),

            SizedBox(height: 40.h),
            Center(
              child: Column(
                children: [
                  Text(
                    'DIGIID v0.1.0-prototype',
                    style: GoogleFonts.roboto(
                      color: Colors.white38,
                      fontSize: 12.sp,
                    ),
                  ),
                  SizedBox(height: 4.h),
                  Text(
                    'Built with Flutter & AWS Serverless (ap-southeast-2)',
                    style: GoogleFonts.roboto(
                      color: Colors.white24,
                      fontSize: 11.sp,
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

  Widget _buildSettingTile({
    required IconData icon,
    required String title,
    required String subtitle,
    Color titleColor = DigiColors.primaryDark,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Container(
        padding: EdgeInsets.all(8.w),
        decoration: BoxDecoration(
          color: DigiColors.lightGrey,
          borderRadius: BorderRadius.circular(10.r),
        ),
        child: Icon(icon, color: titleColor, size: 20),
      ),
      title: Text(
        title,
        style: GoogleFonts.roboto(
          fontWeight: FontWeight.w700,
          fontSize: 14.sp,
          color: titleColor,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: GoogleFonts.roboto(
          fontSize: 11.sp,
          color: DigiColors.textSubtle,
        ),
      ),
      trailing: const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.black26),
      onTap: onTap,
    );
  }
}

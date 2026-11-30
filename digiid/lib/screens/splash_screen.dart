import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/screens/onboarding_screen.dart';
import 'package:digiid/services/auth_service.dart';
import 'package:digiid/screens/scan_retrieve_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _checkInitialState();
  }

  Future<void> _checkInitialState() async {
    await Future.delayed(const Duration(milliseconds: 1800));
    final authenticated = await AuthService().initSession();
    if (!mounted) return;

    if (authenticated && AuthService().isAuthenticated) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ScanRetrieveScreen()),
      );
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const OnboardingScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 90.w,
              height: 90.w,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.08),
                shape: BoxShape.circle,
                border: Border.all(color: DigiColors.accentCyan.withOpacity(0.4), width: 2),
                boxShadow: [
                  BoxShadow(
                    color: DigiColors.accentCyan.withOpacity(0.2),
                    blurRadius: 20,
                    spreadRadius: 2,
                  )
                ],
              ),
              child: Icon(
                Icons.fingerprint_rounded,
                size: 50.sp,
                color: DigiColors.accentCyan,
              ),
            ),
            SizedBox(height: 24.h),
            Text(
              'DIGIID',
              style: GoogleFonts.roboto(
                fontSize: 32.sp,
                fontWeight: FontWeight.w800,
                letterSpacing: 4.0,
                color: Colors.white,
              ),
            ),
            SizedBox(height: 6.h),
            Text(
              'Personal Digital Identity & Data Vault',
              style: GoogleFonts.roboto(
                fontSize: 13.sp,
                color: Colors.white.withOpacity(0.7),
                letterSpacing: 0.8,
              ),
            ),
            SizedBox(height: 40.h),
            SizedBox(
              width: 24.w,
              height: 24.w,
              child: const CircularProgressIndicator(
                strokeWidth: 2.0,
                valueColor: AlwaysStoppedAnimation<Color>(DigiColors.accentCyan),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

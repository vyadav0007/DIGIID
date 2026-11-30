import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/widgets/common_widgets.dart';
import 'package:digiid/screens/auth_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  final List<Map<String, dynamic>> _slides = [
    {
      'title': 'One Universal\nDigital Identity',
      'desc': 'Connect your physical RFID/NFC card to your secure digital persona. Safe, decentralized reference identifiers without exposing private data.',
      'icon': Icons.badge_outlined,
      'badge': 'DIGITAL IDENTITY',
    },
    {
      'title': 'Private Cloud\nData Vault',
      'desc': 'Store your medical records, degrees, and identity credentials in a private Amazon S3 vault protected with end-to-end access rules.',
      'icon': Icons.lock_person_outlined,
      'badge': 'SECURE VAULT',
    },
    {
      'title': 'User-Controlled\nSelective Sharing',
      'desc': 'Never give unrestricted access. Approve or decline specific information fields requested by healthcare or institutions on your terms.',
      'icon': Icons.verified_user_outlined,
      'badge': 'GRANULAR CONSENT',
    },
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.topRight,
              child: TextButton(
                onPressed: () {
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(builder: (_) => const AuthScreen()),
                  );
                },
                child: Text(
                  'Skip',
                  style: GoogleFonts.roboto(
                    color: Colors.white.withOpacity(0.6),
                    fontSize: 14.sp,
                  ),
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (i) => setState(() => _currentPage = i),
                itemBuilder: (context, index) {
                  final slide = _slides[index];
                  return Padding(
                    padding: EdgeInsets.symmetric(horizontal: 28.w),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 110.w,
                          height: 110.w,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.06),
                            shape: BoxShape.circle,
                            border: Border.all(color: DigiColors.accentCyan.withOpacity(0.3), width: 1.5),
                          ),
                          child: Icon(
                            slide['icon'] as IconData,
                            size: 52.sp,
                            color: DigiColors.accentCyan,
                          ),
                        ),
                        SizedBox(height: 36.h),
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 5.h),
                          decoration: BoxDecoration(
                            color: DigiColors.accentCyan.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(16.r),
                          ),
                          child: Text(
                            slide['badge'] as String,
                            style: GoogleFonts.roboto(
                              color: DigiColors.accentCyan,
                              fontSize: 11.sp,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                        SizedBox(height: 20.h),
                        Text(
                          slide['title'] as String,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.roboto(
                            color: Colors.white,
                            fontSize: 26.sp,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        SizedBox(height: 16.h),
                        Text(
                          slide['desc'] as String,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.roboto(
                            color: Colors.white.withOpacity(0.72),
                            fontSize: 14.sp,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 28.w, vertical: 24.h),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_slides.length, (idx) {
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: EdgeInsets.symmetric(horizontal: 4.w),
                        width: _currentPage == idx ? 24.w : 7.w,
                        height: 7.h,
                        decoration: BoxDecoration(
                          color: _currentPage == idx ? DigiColors.accentCyan : Colors.white.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4.r),
                        ),
                      );
                    }),
                  ),
                  SizedBox(height: 32.h),
                  DigiPrimaryButton(
                    text: _currentPage == _slides.length - 1 ? 'Get Started' : 'Next',
                    backgroundColor: DigiColors.accentCyan,
                    textColor: DigiColors.primaryDark,
                    onPressed: () {
                      if (_currentPage < _slides.length - 1) {
                        _pageController.nextPage(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                        );
                      } else {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => const AuthScreen()),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

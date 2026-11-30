import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/widgets/common_widgets.dart';
import 'package:digiid/services/auth_service.dart';
import 'package:digiid/screens/scan_retrieve_screen.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isSignUp = false;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _isPasswordRecovery = false;
  bool _resetCodeSent = false;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _confirmCodeController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _resetCodeController = TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();

  bool _awaitingConfirmation = false;
  String? _errorMessage;

  Future<void> _handleAuth() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final name = _nameController.text.trim();

    try {
      if (_isPasswordRecovery && !_resetCodeSent) {
        await AuthService().requestPasswordReset(email);
        if (!mounted) return;
        setState(() => _resetCodeSent = true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password reset code sent to $email')),
        );
      } else if (_isPasswordRecovery) {
        await AuthService().confirmPasswordReset(
          email: email,
          code: _resetCodeController.text,
          newPassword: _newPasswordController.text,
        );
        if (!mounted) return;
        setState(() {
          _isPasswordRecovery = false;
          _resetCodeSent = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Password updated. Sign in with your new password.'),
          ),
        );
      } else if (_awaitingConfirmation) {
        final code = _confirmCodeController.text.trim();
        await AuthService().confirmSignUp(email, code);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Account verified! Please sign in.')),
        );
        setState(() {
          _awaitingConfirmation = false;
          _isSignUp = false;
        });
      } else if (_isSignUp) {
        await AuthService().signUp(email, password, name);
        if (!mounted) return;
        setState(() {
          _awaitingConfirmation = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Verification code sent to $email')),
        );
      } else {
        await AuthService().signIn(email, password);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ScanRetrieveScreen()),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception:', '').trim();
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _startPasswordRecovery() {
    setState(() {
      _isPasswordRecovery = true;
      _resetCodeSent = false;
      _isSignUp = false;
      _awaitingConfirmation = false;
      _errorMessage = null;
    });
  }

  Future<void> _resendConfirmationCode() async {
    try {
      await AuthService().resendConfirmationCode(_emailController.text.trim());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A new verification code was sent.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception:', '').trim();
        });
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmCodeController.dispose();
    _resetCodeController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      body: SingleChildScrollView(
        child: SizedBox(
          height: size.height,
          child: Stack(
            children: [
              // Top Dark Header matching reference repair_service_ui
              Container(
                height: size.height * 0.40,
                padding: EdgeInsets.symmetric(horizontal: 24.w),
                decoration: const BoxDecoration(color: DigiColors.primaryDark),
                child: SafeArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: 12.h),
                      Row(
                        children: [
                          Icon(
                            Icons.fingerprint_rounded,
                            color: DigiColors.accentCyan,
                            size: 28.sp,
                          ),
                          SizedBox(width: 8.w),
                          Text(
                            'DIGIID',
                            style: GoogleFonts.roboto(
                              color: Colors.white,
                              fontSize: 20.sp,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2.5,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 24.h),
                      Text(
                        _isPasswordRecovery
                            ? 'Recover your\nDigital Identity'
                            : _isSignUp
                            ? 'Create your\nPersonal Vault'
                            : 'Access your\nDigital Identity',
                        style: GoogleFonts.roboto(
                          color: Colors.white,
                          fontSize: 28.sp,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      SizedBox(height: 6.h),
                      Text(
                        _isPasswordRecovery
                            ? 'Reset your Cognito password'
                            : _isSignUp
                            ? 'Centralized identity with granular consent'
                            : 'Sign in to access your linked card and vault',
                        style: GoogleFonts.roboto(
                          color: Colors.white.withOpacity(0.68),
                          fontSize: 13.sp,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom White Container (inspired by reference LoginForm and container layout)
              Positioned(
                bottom: 0,
                width: size.width,
                height: size.height * 0.65,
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_errorMessage != null) ...[
                        Container(
                          padding: EdgeInsets.all(10.w),
                          margin: EdgeInsets.only(bottom: 12.h),
                          decoration: BoxDecoration(
                            color: DigiColors.danger.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12.r),
                            border: Border.all(
                              color: DigiColors.danger.withOpacity(0.3),
                            ),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: GoogleFonts.roboto(
                              color: DigiColors.danger,
                              fontSize: 12.sp,
                            ),
                          ),
                        ),
                      ],

                      if (_isPasswordRecovery && _resetCodeSent) ...[
                        Text(
                          'Enter the reset code and a new password',
                          style: GoogleFonts.roboto(
                            fontWeight: FontWeight.w600,
                            fontSize: 14.sp,
                          ),
                        ),
                        SizedBox(height: 8.h),
                        DigiInputWidget(
                          controller: _resetCodeController,
                          hintText: 'Password reset code',
                          prefixIcon: Icons.lock_clock_outlined,
                        ),
                        SizedBox(height: 14.h),
                        DigiInputWidget(
                          controller: _newPasswordController,
                          hintText: 'New password',
                          labelText: 'NEW PASSWORD',
                          obscureText: true,
                          prefixIcon: Icons.lock_outline,
                        ),
                      ] else if (_awaitingConfirmation) ...[
                        Text(
                          'Enter 6-digit confirmation code',
                          style: GoogleFonts.roboto(
                            fontWeight: FontWeight.w600,
                            fontSize: 14.sp,
                          ),
                        ),
                        SizedBox(height: 8.h),
                        DigiInputWidget(
                          controller: _confirmCodeController,
                          hintText: 'Confirmation Code',
                          prefixIcon: Icons.lock_clock_outlined,
                        ),
                      ] else ...[
                        if (_isSignUp) ...[
                          DigiInputWidget(
                            controller: _nameController,
                            hintText: 'Full Name',
                            labelText: 'LEGAL NAME',
                            prefixIcon: Icons.person_outline,
                          ),
                          SizedBox(height: 14.h),
                        ],
                        DigiInputWidget(
                          controller: _emailController,
                          hintText: 'name@example.com',
                          labelText: 'EMAIL ADDRESS',
                          keyboardType: TextInputType.emailAddress,
                          prefixIcon: Icons.email_outlined,
                        ),
                        SizedBox(height: 14.h),
                        if (!_isPasswordRecovery)
                          DigiInputWidget(
                            controller: _passwordController,
                            hintText: 'Password (min 8 characters)',
                            labelText: 'SECURE PASSWORD',
                            obscureText: _obscurePassword,
                            prefixIcon: Icons.lock_outline,
                            suffixIcon: _obscurePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            onSuffixTap: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                      ],

                      SizedBox(height: 24.h),
                      DigiPrimaryButton(
                        text: _isPasswordRecovery
                            ? _resetCodeSent
                                  ? 'Reset Password'
                                  : 'Send Reset Code'
                            : _awaitingConfirmation
                            ? 'Verify & Continue'
                            : _isSignUp
                            ? 'Register DIGIID'
                            : 'Sign In',
                        isLoading: _isLoading,
                        onPressed: _handleAuth,
                      ),

                      SizedBox(height: 14.h),
                      if (_awaitingConfirmation)
                        TextButton(
                          onPressed: _isLoading
                              ? null
                              : _resendConfirmationCode,
                          child: const Text('Resend verification code'),
                        ),
                      if (!_isSignUp &&
                          !_awaitingConfirmation &&
                          !_isPasswordRecovery)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _startPasswordRecovery,
                            child: const Text('Forgot password?'),
                          ),
                        ),
                      Center(
                        child: TextButton(
                          onPressed: () {
                            setState(() {
                              _isSignUp = !_isSignUp;
                              _isPasswordRecovery = false;
                              _resetCodeSent = false;
                              _awaitingConfirmation = false;
                              _errorMessage = null;
                            });
                          },
                          child: RichText(
                            text: TextSpan(
                              text: _isSignUp
                                  ? 'Already registered? '
                                  : "Don't have a DIGIID? ",
                              style: GoogleFonts.roboto(
                                color: DigiColors.textMuted,
                                fontSize: 13.sp,
                              ),
                              children: [
                                TextSpan(
                                  text: _isSignUp ? 'Sign In' : 'Register Now',
                                  style: GoogleFonts.roboto(
                                    color: DigiColors.primaryDark,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const Spacer(),
                      if (_isPasswordRecovery)
                        TextButton(
                          onPressed: () => setState(() {
                            _isPasswordRecovery = false;
                            _resetCodeSent = false;
                          }),
                          child: const Text('Back to sign in'),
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
}

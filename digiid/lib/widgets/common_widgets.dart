import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';

class DigiPrimaryButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool isLoading;
  final Color backgroundColor;
  final Color textColor;
  final Widget? prefixIcon;

  const DigiPrimaryButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.isLoading = false,
    this.backgroundColor = DigiColors.primaryDark,
    this.textColor = Colors.white,
    this.prefixIcon,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: isLoading ? null : onPressed,
      borderRadius: BorderRadius.circular(32.0),
      child: Container(
        width: double.infinity,
        height: 56.h,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(32.0),
          boxShadow: const [DigiColors.softShadow],
        ),
        child: Center(
          child: isLoading
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (prefixIcon != null) ...[
                      prefixIcon!,
                      SizedBox(width: 8.w),
                    ],
                    Text(
                      text,
                      style: GoogleFonts.roboto(
                        color: textColor,
                        fontSize: 16.sp,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class DigiInputWidget extends StatelessWidget {
  final String hintText;
  final String? labelText;
  final IconData? suffixIcon;
  final IconData? prefixIcon;
  final bool obscureText;
  final TextEditingController? controller;
  final TextInputType keyboardType;
  final VoidCallback? onSuffixTap;
  final ValueChanged<String>? onChanged;

  const DigiInputWidget({
    super.key,
    required this.hintText,
    this.labelText,
    this.suffixIcon,
    this.prefixIcon,
    this.obscureText = false,
    this.controller,
    this.keyboardType = TextInputType.text,
    this.onSuffixTap,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (labelText != null) ...[
          Padding(
            padding: EdgeInsets.only(left: 12.w, bottom: 6.h),
            child: Text(
              labelText!,
              style: GoogleFonts.roboto(
                fontSize: 13.sp,
                fontWeight: FontWeight.w500,
                color: DigiColors.textSubtle,
              ),
            ),
          ),
        ],
        Container(
          alignment: Alignment.centerLeft,
          height: 56.h,
          decoration: BoxDecoration(
            color: DigiColors.lightGrey,
            borderRadius: BorderRadius.circular(32.0),
            border: Border.all(color: DigiColors.borderSubtle, width: 0.8),
          ),
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          child: TextFormField(
            controller: controller,
            obscureText: obscureText,
            keyboardType: keyboardType,
            onChanged: onChanged,
            style: GoogleFonts.roboto(
              fontSize: 14.sp,
              color: DigiColors.primaryDark,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.zero,
              prefixIcon: prefixIcon != null
                  ? Icon(prefixIcon, color: DigiColors.textSubtle, size: 20)
                  : null,
              prefixIconConstraints: BoxConstraints(minWidth: 32.w),
              suffixIcon: suffixIcon != null
                  ? GestureDetector(
                      onTap: onSuffixTap,
                      child: Icon(suffixIcon, color: DigiColors.textSubtle, size: 20),
                    )
                  : null,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              border: InputBorder.none,
              hintText: hintText,
              hintStyle: GoogleFonts.roboto(
                fontSize: 14.sp,
                color: DigiColors.textMuted,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

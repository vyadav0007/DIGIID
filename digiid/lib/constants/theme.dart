import 'package:flutter/material.dart';

class DigiColors {
  // Primary brand palette from reference UI kit
  static const Color primaryDark = Color.fromRGBO(18, 26, 28, 1); // #121A1C
  static const Color secondaryDark = Color.fromRGBO(30, 42, 45, 1);
  static const Color lightGrey = Color.fromRGBO(247, 247, 249, 1); // #F7F7F9
  static const Color cardBg = Colors.white;
  
  // Accents
  static const Color accentCyan = Color(0xFF00C9A7);
  static const Color accentBlue = Color(0xFF1E88E5);
  static const Color textMuted = Color.fromRGBO(124, 124, 124, 1);
  static const Color textSubtle = Color.fromRGBO(105, 108, 121, 1);
  static const Color borderSubtle = Color(0xFFE5E7EB);
  static const Color success = Color(0xFF10B981);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);

  // Common card shadow
  static const BoxShadow softShadow = BoxShadow(
    color: Color.fromRGBO(169, 176, 185, 0.25),
    spreadRadius: 0,
    blurRadius: 10,
    offset: Offset(0, 4),
  );
}

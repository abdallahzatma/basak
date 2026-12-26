import 'package:flutter/material.dart';

abstract final class C {
  static const navy = Color(0xFF0B1526);
  static const navy2 = Color(0xFF15233B);
  static const navy3 = Color(0xFF22324F);
  static const bus = Color(0xFFFFC21A);
  static const teal = Color(0xFF12A575);
  static const tealDark = Color(0xFF07704C);
  static const coral = Color(0xFFE5484D);
  static const coralDark = Color(0xFFB4232C);
  static const amberBg = Color(0xFFFFF3D1);
  static const bg = Color(0xFFF3F5F9);
  static const white = Color(0xFFFFFFFF);
  static const line = Color(0xFFE3E8F0);
  static const muted = Color(0xFF566277);
  static const mutedDark = Color(0xFFA4B3CC);
  static const mint = Color(0xFFE2F5ED);
  static const rose = Color(0xFFFDEBEC);
  static const okOnDark = Color(0xFF6EE7B7);
}

const kFont = 'Tajawal';

TextStyle ts(double size, {FontWeight weight = FontWeight.w400, Color? color, double height = 1.45}) =>
    TextStyle(fontFamily: kFont, fontSize: size, fontWeight: weight, color: color, height: height);

ThemeData appTheme() => ThemeData(
      useMaterial3: true,
      fontFamily: kFont,
      scaffoldBackgroundColor: C.bg,
      colorScheme: ColorScheme.fromSeed(seedColor: C.navy, primary: C.navy, secondary: C.bus, surface: C.white),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: C.bg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        hintStyle: ts(16, color: C.muted),
        border: _border(C.line),
        enabledBorder: _border(C.line),
        focusedBorder: _border(C.navy),
      ),
      snackBarTheme: SnackBarThemeData(contentTextStyle: ts(15, color: C.white), behavior: SnackBarBehavior.floating),
    );

OutlineInputBorder _border(Color color) =>
    OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: color, width: 1.5));

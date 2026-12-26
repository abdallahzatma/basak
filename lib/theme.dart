import 'package:flutter/material.dart';

// ألوان التصميم المعتمد.
abstract final class C {
  static const navy = Color(0xFF1B2340); // الحبر
  static const navy2 = Color(0xFF242D4E);
  static const navy3 = Color(0xFF333D63);
  static const bus = Color(0xFFFFC93C);
  static const olive = Color(0xFF5C7A57);
  static const oliveDark = Color(0xFF3D5A45);
  static const teal = Color(0xFF0F6B4F);
  static const tealDark = Color(0xFF0F6B4F);
  static const coral = Color(0xFFC4472F);
  static const coralDark = Color(0xFFA8321F);
  static const amberBg = Color(0xFFFFF0C7);
  static const bg = Color(0xFFF6F4F1);
  static const white = Color(0xFFFFFFFF);
  static const line = Color(0xFFDDD8D2);
  static const muted = Color(0xFF5A6079);
  static const mutedDark = Color(0xFFA4B3CC);
  static const mint = Color(0xFFE4F0EA);
  static const rose = Color(0xFFFBE8E1);
  static const roadInk = Color(0xFF4A4F68);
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
        enabledBorder: _border(C.navy),
        focusedBorder: _border(C.navy, 3),
      ),
      snackBarTheme: SnackBarThemeData(contentTextStyle: ts(15, color: C.white), behavior: SnackBarBehavior.floating),
    );

UnderlineInputBorder _border(Color color, [double width = 2]) => UnderlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(14)), borderSide: BorderSide(color: color, width: width));

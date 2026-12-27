import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ألوان التصميم المعتمد: قليلة، وكل لون إله معنى واحد.
abstract final class C {
  static const ink = Color(0xFF1F1E47);
  static const navy = Color(0xFF2E2C7F); // العناوين والأزرار
  static const leaf = Color(0xFF71BF47); // لمسات
  static const must = Color(0xFFE2AC2F); // الباص والسواق
  static const mustSoft = Color(0xFFFBF0D3);
  static const green = Color(0xFF2F7426); // مباشر وتمام
  static const greenSoft = Color(0xFFEAF5E3);
  static const amber = Color(0xFF8A5A00); // معلومة قديمة وتأخير
  static const red = Color(0xFFB3311C); // عطل وتنبيه
  static const redSoft = Color(0xFFFBE9E5);
  static const muted = Color(0xFF5A5B72);
  static const faint = Color(0xFF6E7486);
  static const line = Color(0xFFE3E1DB);
  static const bg = Color(0xFFF5F6F2);
  static const white = Color(0xFFFFFFFF);
  static const road = Color(0xFF4A4A70);
  static const skeleton = Color(0xFFE7E5E0);
}

const kFont = 'Tajawal';

TextStyle ts(double size, {FontWeight weight = FontWeight.w500, Color? color, double height = 1.4}) =>
    TextStyle(fontFamily: kFont, fontSize: size, fontWeight: weight, color: color, height: height);

/// انتقال ناعم بين الصفحات: ظهور مع طلوع خفيف.
class _Rise extends PageTransitionsBuilder {
  const _Rise();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final curve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(curve), child: child),
    );
  }
}

OutlineInputBorder _border(Color color, [double width = 2]) =>
    OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: color, width: width));

ThemeData appTheme() => ThemeData(
      useMaterial3: true,
      fontFamily: kFont,
      scaffoldBackgroundColor: C.bg,
      colorScheme: ColorScheme.fromSeed(seedColor: C.navy, primary: C.navy, secondary: C.must, surface: C.white),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: _Rise()}),
      appBarTheme: const AppBarTheme(systemOverlayStyle: SystemUiOverlayStyle.dark),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: C.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        hintStyle: ts(16, color: C.faint),
        border: _border(C.line),
        enabledBorder: _border(C.line),
        focusedBorder: _border(C.ink),
      ),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: C.navy),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF2A3150),
        contentTextStyle: ts(13, weight: FontWeight.w700, color: C.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: C.white,
        showDragHandle: true,
        dragHandleColor: C.line,
        dragHandleSize: Size(48, 5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: C.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );

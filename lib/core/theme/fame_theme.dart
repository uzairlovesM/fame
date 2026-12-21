import 'package:flutter/material.dart';

class FameTheme {
  const FameTheme._();

  static const Color bg = Color(0xFF0C0D14);
  static const Color surface = Color(0xFF151724);
  static const Color surfaceAlt = Color(0xFF1E2235);
  static const Color accentViolet = Color(0xFF8B6CFF);
  static const Color accentCyan = Color(0xFF4CD4E8);
  static const Color accentGold = Color(0xFFF0C66B);
  static const Color ink = Color(0xFFF2F0F8);
  static const Color muted = Color(0xFF9EA2B8);
  static const Color danger = Color(0xFFE85C68);
  static const Color success = Color(0xFF46C995);

  static ThemeData dark() {
    final scheme = const ColorScheme.dark().copyWith(
      primary: accentViolet,
      secondary: accentCyan,
      tertiary: accentGold,
      surface: surface,
      error: danger,
      onPrimary: Colors.white,
      onSurface: ink,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
      ),
    );
  }
}

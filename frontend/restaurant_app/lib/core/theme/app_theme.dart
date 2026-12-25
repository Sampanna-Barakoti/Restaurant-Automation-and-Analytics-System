import 'package:flutter/material.dart';

/// Colours that carry meaning. Kept in one place so every screen says "ready" or "late" the same way.
class AppColors {
  static const accent = Color(0xFFB4532A); // terracotta: the one accent
  static const ink = Color(0xFF3D3D3A); // neutral series colour in charts

  /// The customer app's brand orange. White on it is about 3.5:1, fine for large and bold text and
  /// icons, so small orange text uses [orangeText] instead.
  static const orange = Color(0xFFEA5A00);
  static const orangeText = Color(0xFFB84400); // about 5.5:1 on white

  static const ok = Color(0xFF2E7D32);
  static const okSurface = Color(0xFFE3F1E4);
  static const info = Color(0xFF1565C0);
  static const warn = Color(0xFFB26A00);
  static const warnSurface = Color(0xFFF6E7C8);
  static const danger = Color(0xFFC62828);
}

/// One theme for every role: graphite surfaces, a single terracotta accent, two text weights.
class AppTheme {
  /// Radius scale: controls and cards share 12, small marks use 4.
  static const double radius = 12;
  static const double gap = 16;

  static ThemeData light() => _build(AppColors.accent);

  /// The customer app: the same theme in dark orange on a warm off-white.
  static ThemeData customer() => _build(AppColors.orange, warm: true);

  static ThemeData _build(Color accent, {bool warm = false}) {
    final scheme = ColorScheme.fromSeed(seedColor: accent).copyWith(
      primary: accent,
      onPrimary: Colors.white,
      primaryContainer: warm ? const Color(0xFFFFE6D6) : const Color(0xFFF3E3DB),
      onPrimaryContainer: warm ? const Color(0xFF7A2E00) : const Color(0xFF5A2410),
      surface: Colors.white,
      onSurface: const Color(0xFF1A1A19),
      onSurfaceVariant: const Color(0xFF5E5E5A),
      surfaceContainerLowest: warm ? const Color(0xFFFFF8F3) : const Color(0xFFF7F7F6),
      surfaceContainerLow: const Color(0xFFF2F2F1),
      surfaceContainer: const Color(0xFFEDEDEB),
      surfaceContainerHigh: const Color(0xFFE9E9E6),
      surfaceContainerHighest: const Color(0xFFE4E4E1),
      secondaryContainer: const Color(0xFFE9E9E6),
      onSecondaryContainer: const Color(0xFF1A1A19),
      outline: const Color(0xFF8A8A86),
      outlineVariant: warm ? const Color(0xFFF0E2D8) : const Color(0xFFE1E1DE),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

    // Figures line up in columns; weights stay at 400 to 600.
    TextStyle? t(TextStyle? s, [FontWeight? w]) =>
        s?.copyWith(fontWeight: w, fontFeatures: const [FontFeature.tabularFigures()]);
    final base = ThemeData(colorScheme: scheme).textTheme;
    final text = base.copyWith(
      headlineMedium: t(base.headlineMedium, FontWeight.w500),
      headlineSmall: t(base.headlineSmall, FontWeight.w500),
      titleLarge: t(base.titleLarge, FontWeight.w500),
      titleMedium: t(base.titleMedium, FontWeight.w500),
      titleSmall: t(base.titleSmall, FontWeight.w500),
      bodyLarge: t(base.bodyLarge),
      bodyMedium: t(base.bodyMedium),
      bodySmall: t(base.bodySmall),
      labelLarge: t(base.labelLarge, FontWeight.w500),
      labelMedium: t(base.labelMedium, FontWeight.w500),
      labelSmall: t(base.labelSmall, FontWeight.w500),
    );

    return ThemeData(
      colorScheme: scheme,
      textTheme: text,
      scaffoldBackgroundColor: scheme.surfaceContainerLowest,
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: shape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius)),
        filled: true,
        fillColor: scheme.surface,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: shape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(64, 48), shape: shape, side: BorderSide(color: scheme.outlineVariant)),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: shape)),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
      ),
    );
  }
}

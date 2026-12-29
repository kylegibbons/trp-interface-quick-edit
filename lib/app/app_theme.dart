import 'package:flutter/material.dart';

/// Brand palette shared by the app theme and feature accents.
///
/// Derived from https://coolors.co/354f52-f4442e-bdbbb0-6f9ceb-918ef4.
abstract final class AppPalette {
  /// Deep slate-teal used for primary actions, headings and the app bar.
  static const Color deepTeal = Color(0xFF354F52);

  /// Signal red used for errors, emergencies and recording status.
  static const Color signalRed = Color(0xFFF4442E);

  /// Warm gray used for neutral surfaces, borders and muted fills.
  static const Color warmGray = Color(0xFFBDBBB0);

  /// Clear blue used for secondary actions, focus rings and selection.
  static const Color linkBlue = Color(0xFF6F9CEB);

  /// Soft violet used for tertiary accents and inherited/pattern details.
  static const Color softViolet = Color(0xFF918EF4);
}

/// Builds the Material 3 theme for TRP Quick Edit from [AppPalette].
ThemeData buildAppTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppPalette.deepTeal,
    onPrimary: Colors.white,
    primaryContainer: Color(0xFFC3DFE2),
    onPrimaryContainer: Color(0xFF102326),
    secondary: AppPalette.linkBlue,
    onSecondary: Color(0xFF0B1B33),
    secondaryContainer: Color(0xFFD8E4FC),
    onSecondaryContainer: Color(0xFF102F5A),
    tertiary: AppPalette.softViolet,
    onTertiary: Color(0xFF14123D),
    tertiaryContainer: Color(0xFFE1E0FF),
    onTertiaryContainer: Color(0xFF27236B),
    error: AppPalette.signalRed,
    onError: Color(0xFF2B0500),
    errorContainer: Color(0xFFFCE0DC),
    onErrorContainer: Color(0xFF4A0B03),
    surface: Color(0xFFFBFAF7),
    onSurface: Color(0xFF1F2728),
    surfaceDim: Color(0xFFD9D7CE),
    surfaceBright: Color(0xFFFFFDF8),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xFFF5F3EE),
    surfaceContainer: Color(0xFFEFEDE6),
    surfaceContainerHigh: Color(0xFFE8E6DF),
    surfaceContainerHighest: Color(0xFFE1DFD7),
    onSurfaceVariant: Color(0xFF465255),
    outline: Color(0xFF8B8A80),
    outlineVariant: Color(0xFFC9C7BD),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF2E3839),
    onInverseSurface: Color(0xFFF2F0EA),
    inversePrimary: Color(0xFFA9C7CA),
    surfaceTint: AppPalette.deepTeal,
  );

  final baseTheme = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: const AppBarThemeData(
      backgroundColor: AppPalette.deepTeal,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 2,
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: AppPalette.deepTeal,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: AppPalette.linkBlue,
      dividerColor: scheme.outlineVariant,
      indicatorSize: TabBarIndicatorSize.label,
      labelStyle: const TextStyle(fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppPalette.linkBlue, width: 2),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppPalette.linkBlue,
    ),
  );

  final textTheme = baseTheme.textTheme
      .apply(displayColor: AppPalette.deepTeal, bodyColor: scheme.onSurface)
      .copyWith(
        titleLarge: baseTheme.textTheme.titleLarge?.copyWith(
          color: AppPalette.deepTeal,
        ),
        titleMedium: baseTheme.textTheme.titleMedium?.copyWith(
          color: AppPalette.deepTeal,
        ),
        titleSmall: baseTheme.textTheme.titleSmall?.copyWith(
          color: AppPalette.deepTeal,
        ),
      );

  return baseTheme.copyWith(textTheme: textTheme);
}

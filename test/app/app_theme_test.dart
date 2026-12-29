import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trp_quick_edit/app/app_theme.dart';

void main() {
  test('uses the TRP palette for theme roles', () {
    final theme = buildAppTheme();
    final scheme = theme.colorScheme;

    expect(scheme.primary, AppPalette.deepTeal);
    expect(theme.appBarTheme.backgroundColor, AppPalette.deepTeal);
    expect(theme.textTheme.headlineMedium?.color, AppPalette.deepTeal);
    expect(theme.textTheme.titleMedium?.color, AppPalette.deepTeal);
    expect(scheme.secondary, AppPalette.linkBlue);
    expect(theme.tabBarTheme.indicatorColor, AppPalette.linkBlue);
    expect(theme.progressIndicatorTheme.color, AppPalette.linkBlue);
    expect(scheme.tertiary, AppPalette.softViolet);
    expect(scheme.error, AppPalette.signalRed);
  });

  test('palette matches the coolors values', () {
    expect(AppPalette.deepTeal, const Color(0xFF354F52));
    expect(AppPalette.signalRed, const Color(0xFFF4442E));
    expect(AppPalette.warmGray, const Color(0xFFBDBBB0));
    expect(AppPalette.linkBlue, const Color(0xFF6F9CEB));
    expect(AppPalette.softViolet, const Color(0xFF918EF4));
  });
}

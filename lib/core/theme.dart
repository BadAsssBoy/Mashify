import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import '../services/appearance.dart';

class AppTheme {
  static const seed = Color(0xFF8B6CFF);
  static const background = Color(0xFF0A0A0F);

  /// The closest free font to Spotify's (Figtree). Installed by setup_font.sh.
  static const appFont = 'Figtree';

  static bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  /// True while the light theme is showing. Set by the app each time the theme is built.
  static bool isLight = false;

  /// The latest colors taken from the playing song (used to rebuild a dark theme for the full-screen player).
  static ColorScheme? dynamicScheme;

  /// A soft overlay color that suits the current theme: white on dark, black on light.
  static Color ink(double alpha) => (isLight ? Colors.black : Colors.white).withValues(alpha: alpha);

  static ThemeData dark([ColorScheme? dynamicScheme]) => _build(Brightness.dark, dynamicScheme);

  static ThemeData light([ColorScheme? dynamicScheme]) => _build(Brightness.light, dynamicScheme);

  static ThemeData _build(Brightness brightness, ColorScheme? dyn) {
    final a = Appearance.I;
    final isDark = brightness == Brightness.dark;
    final black = isDark && a.pureBlack;
    final ColorScheme base;
    if (isDark) {
      base = (a.dynamicColors ? dyn : null) ??
          ColorScheme.fromSeed(seedColor: Color(a.accent), brightness: Brightness.dark);
    } else {
      base = ColorScheme.fromSeed(
        seedColor: (a.dynamicColors ? dyn?.primary : null) ?? Color(a.accent),
        brightness: Brightness.light,
      );
    }
    final bg = isDark ? (black ? const Color(0xFF000000) : background) : const Color(0xFFF6F5FA);
    // The accent follows the song (or the chosen color); the background stays neutral
    final cs = isDark
        ? base.copyWith(
            surface: bg,
            surfaceContainerLow: black ? const Color(0xFF09090C) : const Color(0xFF121219),
            surfaceContainer: black ? const Color(0xFF0F0F14) : const Color(0xFF17171F),
            surfaceContainerHigh: black ? const Color(0xFF16161D) : const Color(0xFF1E1E28),
            surfaceContainerHighest: black ? const Color(0xFF1D1D26) : const Color(0xFF262632),
            onSurface: const Color(0xFFF4F3F8),
            onSurfaceVariant: const Color(0xFF9C9AAB),
          )
        : base.copyWith(
            surface: bg,
            surfaceContainerLow: const Color(0xFFF0EFF5),
            surfaceContainer: const Color(0xFFEBEAF1),
            surfaceContainerHigh: const Color(0xFFE4E3EB),
            surfaceContainerHighest: const Color(0xFFDCDBE4),
            onSurface: const Color(0xFF15141C),
            onSurfaceVariant: const Color(0xFF5E5C6E),
          );

    final typography = Typography.material2021(platform: defaultTargetPlatform);
    final text = (isDark ? typography.white : typography.black)
        .apply(bodyColor: cs.onSurface, displayColor: cs.onSurface, fontFamily: appFont);

    return ThemeData(
      useMaterial3: true,
      fontFamily: appFont,
      brightness: brightness,
      colorScheme: cs,
      scaffoldBackgroundColor: bg,
      // no ripple on iOS (native feel), Material sparkle on Android
      splashFactory: isIOS ? NoSplash.splashFactory : InkSparkle.splashFactory,
      textTheme: text.copyWith(
        displaySmall: text.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1),
        headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
        titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? const Color(0xFF15151C) : Colors.white,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
    );
  }
}

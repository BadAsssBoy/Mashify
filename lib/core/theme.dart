import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

class AppTheme {
  static const seed = Color(0xFF8B6CFF);
  static const background = Color(0xFF0A0A0F);

  /// Spotify er font er sabcheye kachakachi free font (Figtree). setup_font.sh diye boshe.
  static const appFont = 'Figtree';

  static bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  static ThemeData dark([ColorScheme? dynamicScheme]) {
    final base = dynamicScheme ??
        ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark);
    // Accent gaan onujayi bodlay, kintu background shob shomoy deep black thake
    final cs = base.copyWith(
      surface: background,
      surfaceContainerLow: const Color(0xFF121219),
      surfaceContainer: const Color(0xFF17171F),
      surfaceContainerHigh: const Color(0xFF1E1E28),
      surfaceContainerHighest: const Color(0xFF262632),
      onSurface: const Color(0xFFF4F3F8),
      onSurfaceVariant: const Color(0xFF9C9AAB),
    );

    final text = Typography.material2021(platform: defaultTargetPlatform)
        .white
        .apply(bodyColor: cs.onSurface, displayColor: cs.onSurface, fontFamily: appFont);

    return ThemeData(
      useMaterial3: true,
      fontFamily: appFont,
      brightness: Brightness.dark,
      colorScheme: cs,
      scaffoldBackgroundColor: background,
      // iOS e ripple nei (native feel), Android e Material sparkle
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
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF15151C),
        showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
    );
  }
}

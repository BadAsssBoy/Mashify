import 'dart:ui';

import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:material_ui/material_ui.dart';

/// Apple "liquid glass" style: blur + saturation boost, translucent
/// gradient fill, thin light border, top specular highlight.
ImageFilter _glassFilter(double blur) =>
    ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp);

/// The "regular" liquid glass material for the current theme.
/// Light: clear (no gray wash) so the refraction and reflections show against a bright page.
LiquidGlassSettings regularGlass(bool light) => light
    // the "regular" light preset rendered gray/dark on a white page; the clear one stays bright
    ? LiquidGlassSettings.ios27Clear(tintAmount: 0.0)
    : LiquidGlassSettings.ios27Regular(brightness: Brightness.dark, tintAmount: 0.5);

/// The "clear" material (more see-through, thinner): for small buttons and chips.
LiquidGlassSettings clearGlass() => LiquidGlassSettings.ios27Clear(tintAmount: 0.0);

/// Wraps a glass widget in the squash and stretch effect when [on].


class GlassPanel extends StatefulWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 24,
    this.blur = 18,
    this.padding,
    this.topOnly = false,
    this.tint,
    this.clear = false,
    this.interactive = false,
  });

  /// Small touchable glass (buttons, chips): adds the iOS-like squash and stretch on drag.
  final bool interactive;

  /// Use the thinner, more transparent "clear" glass.
  final bool clear;

  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry? padding;

  /// if true, only the top two corners are rounded (bottom sheet)
  final bool topOnly;
  final Color? tint;

  @override
  State<GlassPanel> createState() => _GlassPanelState();
}

class _GlassPanelState extends State<GlassPanel> {
  // Small buttons use frosted glass (no shader); other panels use the real liquid glass.

  GlassPanel get w => widget;
  double get radius => widget.radius;
  double get blur => widget.blur;
  bool get topOnly => widget.topOnly;
  bool get clear => widget.clear;
  bool get interactive => widget.interactive;
  Color? get tint => widget.tint;
  EdgeInsetsGeometry? get padding => widget.padding;
  Widget get child => widget.child;

  @override
  Widget build(BuildContext context) {
    // Fully rounded shapes (pill/card) use real Liquid Glass (refraction shader).
    // Sheets with a rounded top keep the old blur glass.
    final light = Theme.of(context).brightness == Brightness.light;
    if (!topOnly) {
      final body = Padding(padding: padding ?? EdgeInsets.zero, child: child);
      // Small buttons scroll with their page. Shader glass loses its shape inside scrolling
      // content (seen in screen recordings), so they use frosted glass made of normal widgets:
      // backdrop blur + tinted gradient + rim + top highlight, close to the nav bar's look.
      if (interactive) {
        final r = BorderRadius.circular(radius);
        final ink = light ? Colors.black : Colors.white;
        return ClipRRect(
          borderRadius: r,
          child: BackdropFilter(
            filter: _glassFilter(16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: r,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: light
                      ? [Colors.white.withValues(alpha: 0.62), Colors.white.withValues(alpha: 0.34)]
                      : [Colors.white.withValues(alpha: 0.26), Colors.white.withValues(alpha: 0.08)],
                ),
                border: Border.all(color: ink.withValues(alpha: light ? 0.12 : 0.34), width: 1.1),
              ),
              child: Stack(
                children: [
                  body,
                  // specular highlight along the top edge
                  Positioned(
                    top: 0,
                    left: radius * 0.6,
                    right: radius * 0.6,
                    height: 1,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [
                            Colors.white.withValues(alpha: 0),
                            Colors.white.withValues(alpha: light ? 0.9 : 0.75),
                            Colors.white.withValues(alpha: 0),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return LiquidGlassLayer(
        settings: clear ? clearGlass() : regularGlass(light),
        child: LiquidGlass(
          shape: LiquidRoundedSuperellipse(borderRadius: radius),
          // light mode: a light wash so the glass does not look dark/black on a white page
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              color: light ? Colors.white.withValues(alpha: 0.50) : null,
            ),
            // touch glow follows the finger on the bigger panels only (small buttons: no glow,
            // it made their glass jump out of place)
            child: interactive
                ? body
                : GlassGlow(
                    hitTestBehavior: HitTestBehavior.translucent,
                    glowColor: light ? Colors.black12 : Colors.white24,
                    glowRadius: 1.2,
                    child: body,
                  ),
          ),
        ),
      );
    }
    final br = topOnly
        ? BorderRadius.vertical(top: Radius.circular(radius))
        : BorderRadius.circular(radius);
    final base = tint ?? const Color(0xFF12121A);
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: _glassFilter(blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: light
                  ? [Colors.white.withValues(alpha: 0.92), Colors.white.withValues(alpha: 0.84)]
                  : [
                      Color.alphaBlend(Colors.white.withValues(alpha: 0.24), base.withValues(alpha: 0.16)),
                      Color.alphaBlend(Colors.white.withValues(alpha: 0.07), base.withValues(alpha: 0.26)),
                    ],
            ),
            border: Border.all(
                color: light ? Colors.black.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.32), width: 1.2),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: light ? 0.12 : 0.28), blurRadius: 24, offset: const Offset(0, 8)),
            ],
          ),
          child: Stack(
            children: [
              Padding(padding: padding ?? EdgeInsets.zero, child: child),
              // specular highlight
              Positioned(
                top: 0,
                left: radius,
                right: radius,
                height: 1,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: 0.9),
                        Colors.white.withValues(alpha: 0),
                      ]),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glass bottom sheet. Wraps the builder's content in glass.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    // floating sheet with all corners rounded, like iOS 26/27, made of real liquid glass
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: GlassPanel(
      radius: 38,
      child: Stack(
        children: [
          Padding(padding: const EdgeInsets.only(top: 22), child: builder(ctx)),
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: (Theme.of(ctx).brightness == Brightness.light ? Colors.black : Colors.white)
                      .withValues(alpha: 0.30),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    ),
  );
}

/// Glass version of AlertDialog (same title/content/actions).
class GlassDialog extends StatelessWidget {
  const GlassDialog({super.key, this.title, this.content, this.actions = const []});

  final Widget? title;
  final Widget? content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: GlassPanel(
        radius: 28,
        padding: const EdgeInsets.fromLTRB(22, 22, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              DefaultTextStyle(
                style: (tt.titleLarge ?? const TextStyle()).copyWith(fontWeight: FontWeight.w800),
                child: title!,
              ),
            if (content != null) ...[
              const SizedBox(height: 14),
              Padding(padding: const EdgeInsets.only(right: 6), child: content!),
            ],
            const SizedBox(height: 10),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
          ],
        ),
      ),
    );
  }
}

class GlassMenuItem<T> {
  const GlassMenuItem(this.value, this.label, this.icon, {this.danger = false});
  final T value;
  final String label;
  final IconData icon;
  final bool danger;
}

/// Glass version of the popup menu: appears at the top-right.
Future<T?> showGlassMenu<T>(BuildContext context, List<GlassMenuItem<T>> items) {
  final cs = Theme.of(context).colorScheme;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'menu',
    barrierColor: Colors.black.withValues(alpha: 0.2),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, __) {
      final top = MediaQuery.paddingOf(ctx).top + 48;
      return Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: EdgeInsets.only(top: top, right: 12),
          child: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              width: 220,
              child: GlassPanel(
                radius: 22,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final it in items)
                      InkWell(
                        onTap: () => Navigator.of(ctx).pop(it.value),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                          child: Row(children: [
                            Icon(it.icon, size: 20, color: it.danger ? cs.error : null),
                            const SizedBox(width: 12),
                            Text(it.label,
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, color: it.danger ? cs.error : null)),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, a, _, child) {
      final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: c,
        child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(c), alignment: Alignment.topRight, child: child),
      );
    },
  );
}


/// Light glass look: no shader and no backdrop copy, so it is cheap inside scrolling content.
class GlassLite extends StatelessWidget {
  const GlassLite({super.key, required this.child, this.radius = 20, this.tint});

  final Widget child;
  final double radius;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final light = Theme.of(context).brightness == Brightness.light;
    final ink = light ? Colors.black : Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [ink.withValues(alpha: light ? 0.07 : 0.20), ink.withValues(alpha: light ? 0.03 : 0.06)],
        ),
        border: Border.all(color: ink.withValues(alpha: light ? 0.10 : 0.22), width: 1),
      ),
      child: Stack(
        children: [
          if (tint != null)
            Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(color: tint, borderRadius: r))),
          child,
        ],
      ),
    );
  }
}

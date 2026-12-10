import 'dart:ui';

import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:material_ui/material_ui.dart';

/// Apple "liquid glass" style: blur + saturation boost, translucent
/// gradient fill, thin light border, top specular highlight.
ImageFilter _glassFilter(double blur) =>
    ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp);

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 24,
    this.blur = 18,
    this.padding,
    this.topOnly = false,
    this.tint,
  });

  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry? padding;

  /// if true, only the top two corners are rounded (bottom sheet)
  final bool topOnly;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    // Fully rounded shapes (pill/card) use real Liquid Glass (refraction shader).
    // Sheets with a rounded top keep the old blur glass.
    if (!topOnly) {
      return LiquidGlassLayer(
        settings: LiquidGlassSettings.ios27Regular(brightness: Brightness.dark),
        child: LiquidGlass(
          shape: LiquidRoundedSuperellipse(borderRadius: radius),
          child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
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
              colors: [
                Color.alphaBlend(Colors.white.withValues(alpha: 0.24), base.withValues(alpha: 0.16)),
                Color.alphaBlend(Colors.white.withValues(alpha: 0.07), base.withValues(alpha: 0.26)),
              ],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.32), width: 1.2),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 24, offset: const Offset(0, 8)),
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
    builder: (ctx) => GlassPanel(
      radius: 30,
      topOnly: true,
      blur: 24,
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
                  color: Colors.white.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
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


/// Light glass look: no shader/blur (for use inside scrolling content, so it doesn't lag).
class GlassLite extends StatelessWidget {
  const GlassLite({super.key, required this.child, this.radius = 20, this.tint});

  final Widget child;
  final double radius;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.20),
            Colors.white.withValues(alpha: 0.06),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
      ),
      child: Stack(
        children: [
          if (tint != null)
            Positioned.fill(
              child: DecoratedBox(decoration: BoxDecoration(color: tint, borderRadius: r)),
            ),
          child,
          // specular highlight line at the top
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
                    Colors.white.withValues(alpha: 0.7),
                    Colors.white.withValues(alpha: 0),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

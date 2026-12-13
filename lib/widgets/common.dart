import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// Network image, rounded, with a fallback.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.url,
    this.fallbackUrl,
    this.size,
    this.radius = 12,
  });

  final String url;
  final String? fallbackUrl;
  final double? size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.music_note_rounded,
          color: Theme.of(context).colorScheme.onSurfaceVariant, size: (size ?? 120) * 0.4),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          // decode at display size instead of full size: less memory and CPU
          memCacheWidth: size == null ? null : (size! * MediaQuery.devicePixelRatioOf(context)).round(),
          fadeInDuration: const Duration(milliseconds: 200),
          fadeOutDuration: Duration.zero,
          placeholder: (_, __) => ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHigh),
          errorWidget: (_, __, ___) => fallbackUrl == null
              ? placeholder
              : CachedNetworkImage(
                  imageUrl: fallbackUrl!,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => placeholder),
        ),
      ),
    );
  }
}

/// Small animated equalizer next to the playing song.
class EqualizerBars extends StatefulWidget {
  const EqualizerBars({super.key, required this.playing, this.color, this.height = 16});

  final bool playing;
  final Color? color;
  final double height;

  @override
  State<EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<EqualizerBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _c.repeat();
  }

  @override
  void didUpdateWidget(EqualizerBars old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_c.isAnimating) _c.repeat();
    if (!widget.playing && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(3, (i) {
          final t = _c.value * 2 * math.pi + i * 1.7;
          final f = widget.playing ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t)).abs() : 0.3;
          return Container(
            width: 3,
            height: widget.height * f,
            margin: const EdgeInsets.symmetric(horizontal: 1.2),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          );
        }),
      ),
    );
  }
}

/// Placeholder row that pulses while loading.
class SkeletonTile extends StatefulWidget {
  const SkeletonTile({super.key});

  @override
  State<SkeletonTile> createState() => _SkeletonTileState();
}

class _SkeletonTileState extends State<SkeletonTile> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100), lowerBound: 0.35, upperBound: 0.8)
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget box(double w, double h, double r) => Container(
        width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(r)));
    return FadeTransition(
      opacity: _c,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(children: [
          box(56, 56, 14),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              box(double.infinity, 14, 6),
              const SizedBox(height: 8),
              box(120, 12, 6),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// A small "press" scale effect: premium feel on both iOS and Android.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.scale = 0.94});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

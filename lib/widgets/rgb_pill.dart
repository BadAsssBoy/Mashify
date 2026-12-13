import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'glass.dart';
import 'throttled_spin.dart';

/// Spotify "Wrapped"-style dark pill: an RGB border that rotates around it.
class RgbPill extends StatefulWidget {
  const RgbPill({super.key, required this.label, required this.onTap, this.icon, this.delay = Duration.zero});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// Delay before items appear one by one when the page opens
  final Duration delay;

  @override
  State<RgbPill> createState() => _RgbPillState();
}

class _RgbPillState extends State<RgbPill> with SingleTickerProviderStateMixin {
  late final ThrottledSpin _spin = ThrottledSpin(this, period: const Duration(seconds: 7), fps: 20);
  bool _down = false;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.45),
        duration: const Duration(milliseconds: 550),
        curve: Curves.easeOutCubic,
        child: _buildPill(context),
      ),
    );
  }

  Widget _buildPill(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: AnimatedScale(
        // Spotify style: shrinks slowly on press, springs back on release
        scale: _down ? 0.96 : 1,
        duration: Duration(milliseconds: _down ? 110 : 320),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _spin,
            builder: (context, child) => GlassLite(
              radius: 19,
              child: CustomPaint(
                painter: _PillBorderPainter(_spin.value),
                child: child,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 9.5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon, size: 18, color: Colors.white),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    widget.label,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5, letterSpacing: -0.2, height: 1.15),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillBorderPainter extends CustomPainter {
  _PillBorderPainter(this.t);

  final double t;

  // From the Wrapped button screenshot: violet + sky blue at the top, olive green at the bottom left/right
  static const _colors = <Color>[
    Color(0xFF8E7CF3), // violet
    Color(0xFF7FD1F2), // sky blue
    Color(0xFF8E7CF3), // violet
    Color(0xFF5F8F2F), // olive green
    Color(0xFF4F7C26), // dark olive
    Color(0xFF6B5FD6), // purple
    Color(0xFF8E7CF3),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(1.2), Radius.circular(size.height / 2));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = SweepGradient(
          colors: _colors,
          transform: GradientRotation(t * 2 * math.pi),
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_PillBorderPainter old) => old.t != t;
}

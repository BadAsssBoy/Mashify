import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Spotify "Wrapped" er moto dark pill — chare ghurte thaka RGB border.
class RgbPill extends StatefulWidget {
  const RgbPill({super.key, required this.label, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  State<RgbPill> createState() => _RgbPillState();
}

class _RgbPillState extends State<RgbPill> with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
  bool _down = false;

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
        scale: _down ? 0.95 : 1,
        duration: const Duration(milliseconds: 120),
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _spin,
            builder: (context, child) => CustomPaint(
              painter: _PillBorderPainter(_spin.value),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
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
                        color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: -0.2),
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

  static const _colors = <Color>[
    Color(0xFF7C4DFF),
    Color(0xFF40C4FF),
    Color(0xFF69F0AE),
    Color(0xFFFFEE58),
    Color(0xFFFF5252),
    Color(0xFFE040FB),
    Color(0xFF7C4DFF),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(1.2), Radius.circular(size.height / 2));
    canvas.drawRRect(rrect, Paint()..color = const Color(0xFF1B1B1D));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..shader = SweepGradient(
          colors: _colors,
          transform: GradientRotation(t * 2 * math.pi),
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_PillBorderPainter old) => old.t != t;
}

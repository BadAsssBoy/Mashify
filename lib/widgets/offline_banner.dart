import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/net_state.dart';

/// Small pill at the top of the screen while there is no internet.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: math.max(2.0, (pad - 22) / 2),
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: ValueListenableBuilder<NetInfo>(
          valueListenable: NetState.info,
          builder: (context, n, _) => AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: n.online
                ? const SizedBox.shrink(key: ValueKey('on'))
                : Center(
                    key: const ValueKey('off'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A2A33).withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                      ),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.cloud_off_rounded, size: 13, color: Colors.white70),
                        SizedBox(width: 6),
                        Text('Offline · saved songs only',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white70)),
                      ]),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

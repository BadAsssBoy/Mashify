
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../screens/now_playing_screen.dart';
import '../services/player_controller.dart';
import 'common.dart';
import 'glass.dart';
import '../core/theme.dart';

/// A frosted-glass mini player floating at the bottom.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final v = c.current;
    final cs = Theme.of(context).colorScheme;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      transitionBuilder: (child, a) => SlideTransition(
        position: Tween(begin: const Offset(0, 1.2), end: Offset.zero)
            .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
      child: v == null
          ? const SizedBox.shrink()
          : _MiniTap(
              key: const ValueKey('mini'),
              onOpen: () => NowPlayingScreen.open(context),
              child: GlassPanel(
                radius: 26,
                tint: Color.alphaBlend(cs.primary.withValues(alpha: 0.10), const Color(0xFF12121A)),
                child: Padding(
                  padding: EdgeInsets.zero,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 8, 4, 6),
                          child: Row(
                            children: [
                              Hero(
                                tag: 'now-art',
                                child: Artwork(url: v.thumb, size: 48, radius: 12),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(v.cleanTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                            fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text(v.cleanArtist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(color: cs.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              _PlayButton(controller: c),
                              IconButton(
                                icon: const Icon(Icons.skip_next_rounded, size: 30),
                                onPressed: c.hasNext
                                    ? () {
                                        HapticFeedback.lightImpact();
                                        c.next();
                                      }
                                    : null,
                              ),
                            ],
                          ),
                        ),
                        StreamBuilder<Duration>(
                          stream: c.player.positionStream,
                          builder: (context, snap) {
                            final total = c.player.duration?.inMilliseconds ?? 0;
                            final pos = snap.data?.inMilliseconds ?? 0;
                            return LinearProgressIndicator(
                              value: total > 0 ? (pos / total).clamp(0.0, 1.0).toDouble() : 0,
                              minHeight: 2.5,
                              backgroundColor: AppTheme.ink(0.06),
                              valueColor: AlwaysStoppedAnimation(cs.primary),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
              ),
            ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.controller});

  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerState>(
      stream: controller.player.playerStateStream,
      builder: (context, snap) {
        final s = snap.data;
        final busy = controller.isResolving ||
            s?.processingState == ProcessingState.loading ||
            s?.processingState == ProcessingState.buffering;
        if (busy) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator.adaptive(strokeWidth: 2.5)),
          );
        }
        final playing = s?.playing ?? false;
        return IconButton(
          icon: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey(playing), size: 32),
          ),
          onPressed: () {
            HapticFeedback.lightImpact();
            controller.togglePlay();
          },
        );
      },
    );
  }
}

/// Tap and swipe-up don't use a gesture arena (Listener), so a tap is never lost.
class _MiniTap extends StatefulWidget {
  const _MiniTap({super.key, required this.onOpen, required this.child});

  final VoidCallback onOpen;
  final Widget child;

  @override
  State<_MiniTap> createState() => _MiniTapState();
}

class _MiniTapState extends State<_MiniTap> {
  Offset? _down;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  void _open() {
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 600)) return;
    _last = now;
    widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _down = e.position,
      onPointerCancel: (_) => _down = null,
      onPointerUp: (e) {
        final d = _down;
        _down = null;
        if (d == null) return;
        final dx = (e.position.dx - d.dx).abs();
        final dy = e.position.dy - d.dy;
        if (dy < -40 && dy.abs() > dx) {
          _open(); // swipe up
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: widget.child,
      ),
    );
  }
}

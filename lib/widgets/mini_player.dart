import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../screens/now_playing_screen.dart';
import '../services/player_controller.dart';
import 'common.dart';

/// Niche bhese thaka frosted-glass mini player.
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
          : GestureDetector(
              key: const ValueKey('mini'),
              onTap: () => NowPlayingScreen.open(context),
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) < -250) NowPlayingScreen.open(context);
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(
                        cs.primary.withValues(alpha: 0.12),
                        cs.surfaceContainerHigh.withValues(alpha: 0.78),
                      ),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                    ),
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
                              backgroundColor: Colors.white.withValues(alpha: 0.06),
                              valueColor: AlwaysStoppedAnimation(cs.primary),
                            );
                          },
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

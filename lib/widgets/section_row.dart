import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/player_controller.dart';
import 'common.dart';
import 'track_menu.dart';

/// Spotify / YT Music er moto horizontal carousel.
class SectionRow extends StatelessWidget {
  const SectionRow({
    super.key,
    required this.title,
    required this.videos,
    required this.onPlay,
    this.failed = false,
    this.onRetry,
    this.onSeeAll,
  });

  final String title;
  final List<Track>? videos; // null = loading
  final void Function(int index) onPlay;
  final bool failed;
  final VoidCallback? onRetry;
  final VoidCallback? onSeeAll; // "See all" — pura category

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final current = PlayerScope.of(context).current;

    Widget body;
    if (failed) {
      body = SizedBox(
        height: 60,
        child: Center(
          child: TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Couldn\'t load. Tap to retry'),
          ),
        ),
      );
    } else if (videos == null) {
      body = SizedBox(
        height: 214,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: 4,
          separatorBuilder: (_, __) => const SizedBox(width: 14),
          itemBuilder: (_, __) => const _CardSkeleton(),
        ),
      );
    } else {
      body = SizedBox(
        height: 214,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: videos!.length + (onSeeAll != null ? 1 : 0),
          separatorBuilder: (_, __) => const SizedBox(width: 14),
          itemBuilder: (context, i) {
            if (i == videos!.length) {
              return Pressable(
                scale: 0.96,
                onTap: onSeeAll,
                child: SizedBox(
                  width: 110,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        margin: const EdgeInsets.only(top: 43),
                        decoration: BoxDecoration(color: cs.surfaceContainerHigh, shape: BoxShape.circle),
                        child: const Icon(Icons.arrow_forward_rounded),
                      ),
                      const SizedBox(height: 10),
                      Text('See all', style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              );
            }
            final v = videos![i];
            final isCurrent = current?.id == v.id;
            return Pressable(
              scale: 0.96,
              onTap: () {
                HapticFeedback.selectionClick();
                onPlay(i);
              },
              onLongPress: () => showTrackMenu(context, v),
              child: SizedBox(
                width: 150,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(children: [
                      Artwork(url: v.thumb, size: 150, radius: 16),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(formatDuration(v.duration),
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    Text(v.cleanTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? cs.primary : cs.onSurface)),
                    const SizedBox(height: 2),
                    Text(v.cleanArtist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 12, 4),
          child: Row(
            children: [
              Expanded(child: Text(title, style: tt.titleLarge)),
              if (onSeeAll != null)
                TextButton(
                  onPressed: onSeeAll,
                  child: const Text('See all'),
                ),
            ],
          ),
        ),
        body,
      ],
    );
  }
}

class _CardSkeleton extends StatefulWidget {
  const _CardSkeleton();

  @override
  State<_CardSkeleton> createState() => _CardSkeletonState();
}

class _CardSkeletonState extends State<_CardSkeleton> with SingleTickerProviderStateMixin {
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
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        box(150, 150, 16),
        const SizedBox(height: 10),
        box(130, 12, 6),
        const SizedBox(height: 8),
        box(80, 10, 6),
      ]),
    );
  }
}

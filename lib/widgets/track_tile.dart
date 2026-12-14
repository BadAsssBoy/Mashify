import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/downloads.dart';
import '../services/player_controller.dart';
import 'common.dart';
import 'track_menu.dart';

class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.isCurrent = false,
    this.onRemove,
    this.removeLabel = 'Remove',
  });

  final Track track;
  final VoidCallback onTap;
  final bool isCurrent;
  final VoidCallback? onRemove;
  final String removeLabel;

  void _menu(BuildContext context) =>
      showTrackMenu(context, track, onRemove: onRemove, removeLabel: removeLabel);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final player = PlayerScope.read(context).player;

    return Pressable(
      scale: 0.97,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      onLongPress: () => _menu(context),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
        decoration: BoxDecoration(
          color: isCurrent ? cs.primary.withValues(alpha: 0.10) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Artwork(url: track.thumb, size: 56, radius: 14),
                if (isCurrent)
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: StreamBuilder<bool>(
                      stream: player.playingStream,
                      builder: (_, s) => EqualizerBars(playing: s.data ?? false, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.cleanTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: isCurrent ? cs.primary : cs.onSurface,
                        ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      // small mark when the song is saved on the phone
                      ListenableBuilder(
                        listenable: Downloads.I,
                        builder: (_, __) => Downloads.I.has(track.id)
                            ? Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: Icon(Icons.download_done_rounded, size: 15, color: cs.primary),
                              )
                            : const SizedBox.shrink(),
                      ),
                      Expanded(
                        child: Text(
                          '${track.cleanArtist}  ·  ${formatDuration(track.duration)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.more_vert_rounded, color: cs.onSurfaceVariant),
              onPressed: () => _menu(context),
            ),
          ],
        ),
      ),
    );
  }
}

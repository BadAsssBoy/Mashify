import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../services/downloads.dart';
import '../services/library_controller.dart';
import '../services/net_state.dart';
import '../services/player_controller.dart';
import 'common.dart';
import 'glass.dart';

void toast(ScaffoldMessengerState m, String msg) {
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(
    content: GlassPanel(
      radius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600)),
    ),
    behavior: SnackBarBehavior.floating,
    backgroundColor: Colors.transparent,
    elevation: 0,
    padding: EdgeInsets.zero,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
    duration: const Duration(seconds: 2),
  ));
}

/// Small text dialog (playlist name, rename...). Returns null on cancel.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirm = 'Save',
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => GlassDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim().isEmpty ? null : ctrl.text.trim()),
          child: Text(confirm),
        ),
      ],
    ),
  );
}

/// The song's "..." menu, Spotify style.
Future<void> showTrackMenu(
  BuildContext context,
  Track t, {
  VoidCallback? onRemove,
  String removeLabel = 'Remove',
}) {
  HapticFeedback.mediumImpact();
  final messenger = ScaffoldMessenger.of(context);
  final lib = LibraryScope.read(context);
  final player = PlayerScope.read(context);

  return showGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) {
      final cs = Theme.of(sheet).colorScheme;
      void close() => Navigator.of(sheet).pop();
      final liked = lib.isLiked(t.id);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(children: [
                Artwork(url: t.thumb, size: 56, radius: 12),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.cleanTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(sheet).textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(t.cleanArtist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: liked ? cs.primary : null),
              title: Text(liked ? 'Remove from Liked Songs' : 'Add to Liked Songs'),
              onTap: () {
                final now = lib.toggleLike(t);
                close();
                toast(messenger, now ? 'Added to Liked Songs' : 'Removed from Liked Songs');
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_rounded),
              title: const Text('Add to playlist'),
              onTap: () {
                close();
                showPlaylistPicker(context, t);
              },
            ),
            ListTile(
              leading: const Icon(Icons.queue_play_next_rounded),
              title: const Text('Play next'),
              onTap: () {
                player.playNext(t);
                close();
                toast(messenger, 'Will play next');
              },
            ),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: const Text('Add to queue'),
              onTap: () {
                player.addToQueue(t);
                close();
                toast(messenger, 'Added to queue');
              },
            ),
            if (Platform.isAndroid)
              ListenableBuilder(
                listenable: Downloads.I,
                builder: (ctx, _) {
                  final dl = Downloads.I;
                  switch (dl.statusOf(t.id)) {
                    case DownloadStatus.done:
                      return ListTile(
                        leading: Icon(Icons.download_done_rounded, color: cs.primary),
                        title: const Text('Downloaded'),
                        subtitle: const Text('Tap to remove from this phone'),
                        onTap: () {
                          dl.remove(t.id);
                          close();
                          toast(messenger, 'Download removed');
                        },
                      );
                    case DownloadStatus.downloading:
                      return ListTile(
                        leading: ValueListenableBuilder<double>(
                          valueListenable: dl.progress,
                          builder: (_, p, __) => SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(value: p <= 0 ? null : p, strokeWidth: 2.5),
                          ),
                        ),
                        title: ValueListenableBuilder<double>(
                          valueListenable: dl.progress,
                          builder: (_, p, __) => Text('Downloading ${(p * 100).round()}%'),
                        ),
                        subtitle: const Text('Tap to cancel'),
                        onTap: () {
                          dl.cancel(t.id);
                          close();
                        },
                      );
                    case DownloadStatus.queued:
                      return ListTile(
                        leading: const Icon(Icons.schedule_rounded),
                        title: Text(dl.waiting ?? 'Waiting to download'),
                        subtitle: const Text('Tap to cancel'),
                        onTap: () {
                          dl.cancel(t.id);
                          close();
                        },
                      );
                    case DownloadStatus.failed:
                    case DownloadStatus.none:
                      final failed = dl.statusOf(t.id) == DownloadStatus.failed;
                      return ListTile(
                        leading: Icon(failed ? Icons.error_outline_rounded : Icons.download_rounded,
                            color: failed ? cs.error : null),
                        title: Text(failed ? 'Download failed. Try again' : 'Download'),
                        onTap: () {
                          dl.enqueue(t);
                          close();
                          toast(
                              messenger,
                              dl.wifiOnly && !NetState.onWifi
                                  ? 'Will download when Wi-Fi is on'
                                  : 'Downloading…');
                        },
                      );
                  }
                },
              ),
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: const Text('Copy link'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: t.link));
                close();
                toast(messenger, 'Link copied');
              },
            ),
            if (onRemove != null)
              ListTile(
                leading: Icon(Icons.remove_circle_outline_rounded, color: cs.error),
                title: Text(removeLabel, style: TextStyle(color: cs.error)),
                onTap: () {
                  close();
                  onRemove();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// Which playlist to add to, plus creating a new playlist.
Future<void> showPlaylistPicker(BuildContext context, Track t) {
  final messenger = ScaffoldMessenger.of(context);
  final lib = LibraryScope.read(context);

  return showGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Add to playlist', style: Theme.of(context).textTheme.titleLarge),
                  ),
                ),
                ListTile(
                  leading: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.add_rounded),
                  ),
                  title: const Text('New playlist'),
                  onTap: () async {
                    final name = await promptText(context,
                        title: 'New playlist', hint: 'Playlist name', confirm: 'Create');
                    if (name == null) return;
                    final p = lib.createPlaylist(name);
                    lib.addToPlaylist(p.id, t);
                    if (sheet.mounted) Navigator.of(sheet).pop();
                    toast(messenger, 'Added to ${p.name}');
                  },
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final p in lib.playlists)
                        ListTile(
                          leading: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10)),
                            child: const Icon(Icons.queue_music_rounded),
                          ),
                          title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${p.tracks.length} songs'),
                          trailing: lib.inPlaylist(p.id, t.id)
                              ? Icon(Icons.check_circle_rounded, color: cs.primary)
                              : null,
                          onTap: () {
                            if (lib.inPlaylist(p.id, t.id)) {
                              lib.removeFromPlaylist(p.id, t.id);
                              toast(messenger, 'Removed from ${p.name}');
                            } else {
                              lib.addToPlaylist(p.id, t);
                              toast(messenger, 'Added to ${p.name}');
                            }
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    ),
  );
}

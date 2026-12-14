import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';
import 'package:flutter/services.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/downloads.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_menu.dart';
import '../widgets/track_tile.dart';

enum CollectionKind { liked, recents, playlist, downloads }

/// Songs in Liked Songs / Recently played / a playlist.
class CollectionScreen extends StatelessWidget {
  const CollectionScreen({super.key, required this.kind, this.playlistId});

  final CollectionKind kind;
  final String? playlistId;

  @override
  Widget build(BuildContext context) {
    if (kind != CollectionKind.downloads) return _body(context);
    // the downloads list changes as songs finish or are removed
    return ListenableBuilder(listenable: Downloads.I, builder: (ctx, _) => _body(ctx));
  }

  Widget _body(BuildContext context) {
    final lib = LibraryScope.of(context);
    final c = PlayerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final Playlist? pl = kind == CollectionKind.playlist ? lib.playlist(playlistId ?? '') : null;
    late final String title;
    late final List<Track> tracks;
    late final Widget cover;

    switch (kind) {
      case CollectionKind.liked:
        title = 'Liked Songs';
        tracks = lib.liked;
        cover = _GradientCover(icon: Icons.favorite_rounded, colors: [cs.primary, const Color(0xFF3B2DB5)]);
      case CollectionKind.recents:
        title = 'Recently played';
        tracks = lib.recents;
        cover = const _GradientCover(
            icon: Icons.history_rounded, colors: [Color(0xFF0D7377), Color(0xFF14274E)]);
      case CollectionKind.downloads:
        title = 'Downloads';
        tracks = Downloads.I.tracks;
        cover = const _GradientCover(
            icon: Icons.download_done_rounded, colors: [Color(0xFF1E8E5A), Color(0xFF14274E)]);
      case CollectionKind.playlist:
        title = pl?.name ?? 'Playlist';
        tracks = pl?.tracks ?? const [];
        cover = tracks.isEmpty
            ? const _GradientCover(
                icon: Icons.queue_music_rounded, colors: [Color(0xFF5038A0), Color(0xFF1E1E28)])
            : Artwork(url: tracks.first.art, fallbackUrl: tracks.first.artFallback, radius: 20);
    }

    // if the playlist was deleted, leave this screen
    if (kind == CollectionKind.playlist && pl == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
      });
    }

    return Scaffold(
      bottomNavigationBar: c.current == null
          ? null
          : const SafeArea(
              top: false,
              child: Padding(padding: EdgeInsets.fromLTRB(10, 0, 10, 10), child: MiniPlayer()),
            ),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            backgroundColor: Colors.transparent,
            actions: [
              if (kind == CollectionKind.playlist && pl != null)
                IconButton(
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () async {
                    final v = await showGlassMenu<String>(context, const [
                      GlassMenuItem('rename', 'Rename', Icons.edit_rounded),
                      GlassMenuItem('delete', 'Delete playlist', Icons.delete_outline_rounded, danger: true),
                    ]);
                    if (v == 'rename') {
                      if (!context.mounted) return;
                      final name = await promptText(context,
                          title: 'Rename playlist', initial: pl.name, hint: 'Playlist name');
                      if (name != null) lib.renamePlaylist(pl.id, name);
                    } else if (v == 'delete') {
                      if (!context.mounted) return;
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => GlassDialog(
                          title: const Text('Delete playlist?'),
                          content: Text('"${pl.name}" will be removed. Your songs stay in Liked Songs.'),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
                            FilledButton(
                                onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
                          ],
                        ),
                      );
                      if (ok == true) lib.deletePlaylist(pl.id);
                    }
                  },
                ),
              if ((kind == CollectionKind.liked || kind == CollectionKind.playlist) &&
                  tracks.isNotEmpty &&
                  Downloads.I.supported)
                IconButton(
                  tooltip: 'Download all',
                  icon: const Icon(Icons.download_rounded),
                  onPressed: () {
                    Downloads.I.enqueueAll(tracks);
                    toast(ScaffoldMessenger.of(context), 'Downloading ${plural(tracks.length, 'song')}…');
                  },
                ),
              if (kind == CollectionKind.downloads && tracks.isNotEmpty)
                IconButton(
                  tooltip: 'Remove all downloads',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => GlassDialog(
                        title: const Text('Remove all downloads?'),
                        content: const Text('The songs will be deleted from this phone.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
                          FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remove')),
                        ],
                      ),
                    );
                    if (ok == true) Downloads.I.removeAll();
                  },
                ),
              if (kind == CollectionKind.recents && tracks.isNotEmpty)
                IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: lib.clearRecents,
                ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
              child: Column(
                children: [
                  SizedBox(width: 200, height: 200, child: cover),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(title, style: tt.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                        kind == CollectionKind.downloads && tracks.isNotEmpty
                            ? '${plural(tracks.length, 'song')} · ${Downloads.fmt(Downloads.I.totalBytes)}'
                            : plural(tracks.length, 'song'),
                        style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: tracks.isEmpty ? null : () => c.shufflePlay(tracks),
                        icon: const Icon(Icons.shuffle_rounded),
                        label: const Text('Shuffle'),
                      ),
                      const Spacer(),
                      Pressable(
                        scale: 0.92,
                        onTap: tracks.isEmpty
                            ? null
                            : () {
                                HapticFeedback.mediumImpact();
                                c.playFrom(tracks, 0);
                              },
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: tracks.isEmpty ? cs.surfaceContainerHighest : cs.primary,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.play_arrow_rounded,
                              size: 36, color: tracks.isEmpty ? cs.onSurfaceVariant : cs.onPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
          if (tracks.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 32),
                child: Text(
                  switch (kind) {
                    CollectionKind.liked => 'Tap the heart on any song to save it here.',
                    CollectionKind.recents => 'Songs you play will show up here.',
                    CollectionKind.playlist => 'Empty playlist. Use "Add to playlist" on any song.',
                    CollectionKind.downloads =>
                      'Songs you download are saved here and play without internet.\nUse "Download" in a song\'s menu.',
                  },
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (context, i) {
                final t = tracks[i];
                return TrackTile(
                  track: t,
                  isCurrent: c.current?.id == t.id,
                  onTap: () => c.playFrom(tracks, i),
                  removeLabel: switch (kind) {
                    CollectionKind.liked => 'Remove from Liked Songs',
                    CollectionKind.playlist => 'Remove from this playlist',
                    CollectionKind.recents => 'Remove',
                    CollectionKind.downloads => 'Remove download',
                  },
                  onRemove: switch (kind) {
                    CollectionKind.liked => () => lib.removeFromLiked(t.id),
                    CollectionKind.playlist => () => lib.removeFromPlaylist(pl?.id ?? '', t.id),
                    CollectionKind.recents => null,
                    CollectionKind.downloads => () => Downloads.I.remove(t.id),
                  },
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class _GradientCover extends StatelessWidget {
  const _GradientCover({required this.icon, required this.colors});

  final IconData icon;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Icon(icon, size: 72, color: Colors.white),
    );
  }
}

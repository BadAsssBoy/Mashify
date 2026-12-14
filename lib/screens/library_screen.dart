import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/downloads.dart';
import '../services/library_controller.dart';
import '../widgets/common.dart';
import '../widgets/track_menu.dart';
import 'collection_screen.dart';

/// "Your Library": Liked Songs, Recently played and your own playlists.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  void _open(BuildContext context, CollectionKind kind, {String? id}) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CollectionScreen(kind: kind, playlistId: id)),
    );
  }

  Future<void> _create(BuildContext context) async {
    final lib = LibraryScope.read(context);
    final name = await promptText(context, title: 'New playlist', hint: 'Playlist name', confirm: 'Create');
    if (name == null) return;
    final p = lib.createPlaylist(name);
    if (context.mounted) _open(context, CollectionKind.playlist, id: p.id);
  }

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Your Library',
                        style: tt.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1)),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _create(context),
                    child: const GlassPanel(
                      radius: 26,
                      child: SizedBox(
                        width: 52,
                        height: 52,
                        child: Center(child: Icon(Icons.add_rounded, size: 28)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _Row(
              cover: _IconCover(icon: Icons.favorite_rounded, colors: [cs.primary, const Color(0xFF3B2DB5)]),
              title: 'Liked Songs',
              subtitle: 'Playlist · ${plural(lib.liked.length, 'song')}',
              onTap: () => _open(context, CollectionKind.liked),
            ),
            _Row(
              cover: const _IconCover(
                  icon: Icons.history_rounded, colors: [Color(0xFF0D7377), Color(0xFF14274E)]),
              title: 'Recently played',
              subtitle: plural(lib.recents.length, 'song'),
              onTap: () => _open(context, CollectionKind.recents),
            ),
            if (Downloads.I.supported)
              ListenableBuilder(
                listenable: Downloads.I,
                builder: (context, _) {
                  final d = Downloads.I;
                  final busy = d.queuedCount > 0;
                  return _Row(
                    cover: const _IconCover(
                        icon: Icons.download_done_rounded, colors: [Color(0xFF1E8E5A), Color(0xFF14274E)]),
                    title: 'Downloads',
                    subtitle: busy
                        ? (d.waiting ?? 'Downloading ${plural(d.queuedCount, 'song')}…')
                        : (d.count == 0 ? 'Play without internet' : '${plural(d.count, 'song')} · ${Downloads.fmt(d.totalBytes)}'),
                    onTap: () => _open(context, CollectionKind.downloads),
                  );
                },
              ),
            if (lib.playlists.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
                child: Column(
                  children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [cs.primary.withValues(alpha: 0.5), const Color(0xFF3B2DB5).withValues(alpha: 0.5)],
                        ),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                      ),
                      child: const Icon(Icons.queue_music_rounded, size: 40),
                    ),
                    const SizedBox(height: 16),
                    Text('Create your first playlist',
                        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text('Group your favourite songs the way you like.',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => _create(context),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('New playlist'),
                    ),
                  ],
                ),
              )
            else
              for (final p in lib.playlists)
                _Row(
                  cover: _PlaylistCover(tracks: p.tracks),
                  title: p.name,
                  subtitle: 'Playlist · ${plural(p.tracks.length, 'song')}',
                  onTap: () => _open(context, CollectionKind.playlist, id: p.id),
                ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.cover, required this.title, required this.subtitle, required this.onTap});

  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.98,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.12),
              Colors.white.withValues(alpha: 0.04),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(
          children: [
            SizedBox(width: 64, height: 64, child: cover),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ],
              ),
            ),
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
              child: Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }
}

class _IconCover extends StatelessWidget {
  const _IconCover({required this.icon, required this.colors});

  final IconData icon;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Icon(icon, color: Colors.white),
    );
  }
}

/// Artwork of the playlist's first song, or an icon if empty.
class _PlaylistCover extends StatelessWidget {
  const _PlaylistCover({required this.tracks});

  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) {
      return _IconCover(
          icon: Icons.queue_music_rounded,
          colors: [Theme.of(context).colorScheme.surfaceContainerHighest, const Color(0xFF1E1E28)]);
    }
    return Artwork(url: tracks.first.thumb, radius: 18);
  }
}

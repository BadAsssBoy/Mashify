import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/library_controller.dart';
import '../widgets/common.dart';
import '../services/update_service.dart';
import '../widgets/track_menu.dart';
import '../widgets/update_sheet.dart';
import 'collection_screen.dart';

/// "Your Library" — Liked Songs, Recently played ar nijer playlist gulo.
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
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(child: Text('Your Library', style: tt.headlineSmall)),
                  IconButton.filledTonal(
                    tooltip: 'New playlist',
                    onPressed: () => _create(context),
                    icon: const Icon(Icons.add_rounded),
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
            if (lib.playlists.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
                child: Column(
                  children: [
                    Icon(Icons.queue_music_rounded, size: 48, color: cs.onSurfaceVariant),
                    const SizedBox(height: 12),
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
            const SizedBox(height: 16),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(Icons.system_update_rounded, color: cs.onSurfaceVariant),
              title: const Text('Check for updates'),
              subtitle: FutureBuilder<String>(
                future: UpdateService.currentVersion(),
                builder: (_, snap) => Text('Mashify v${snap.data ?? ''}'),
              ),
              onTap: () => checkForUpdate(context, manual: true),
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
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            SizedBox(width: 60, height: 60, child: cover),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 3),
                  Text(subtitle, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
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
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Icon(icon, color: Colors.white),
    );
  }
}

/// Playlist er prothom gaan er artwork, na thakle icon.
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
    return Artwork(url: tracks.first.thumb, radius: 12);
  }
}

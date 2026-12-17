import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/glass.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/downloads.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../widgets/common.dart';
import '../widgets/track_menu.dart';
import '../widgets/track_tile.dart';
import 'collection_screen.dart';
import '../core/theme.dart';

enum _Filter { playlists, liked, recent, downloaded }

enum _Sort { recent, az, artist }

/// One item of the "everything" view: a built-in list or a playlist of the user.
class _Entry {
  const _Entry({
    required this.title,
    required this.subtitle,
    required this.tracks,
    required this.kind,
    this.playlist,
    this.icon,
    this.colors,
  });

  final String title;
  final String subtitle;
  final List<Track> tracks;
  final CollectionKind kind;
  final Playlist? playlist;
  final IconData? icon;
  final List<Color>? colors;
}

/// Library: filter chips, list / grid switch, sorting and search.
/// With no chip selected it shows Liked Songs, Recently played, Downloads and your playlists.
/// A chip narrows it down: Playlists, or the songs of Liked / Recent / Downloaded.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  static const _gridKey = 'library_grid';

  bool _grid = false;
  _Filter? _filter;
  _Sort _sort = _Sort.recent;
  bool _searching = false;
  final TextEditingController _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadView();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _loadView() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_gridKey);
      if (v != null && mounted) setState(() => _grid = v);
    } catch (_) {/* keep the default */}
  }

  Future<void> _setGrid(bool v) async {
    setState(() => _grid = v);
    try {
      await (await SharedPreferences.getInstance()).setBool(_gridKey, v);
    } catch (_) {}
  }

  void _open(CollectionKind kind, {String? id}) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CollectionScreen(kind: kind, playlistId: id)),
    );
  }

  Future<void> _create() async {
    final lib = LibraryScope.read(context);
    final name = await promptText(context, title: 'New playlist', hint: 'Playlist name', confirm: 'Create');
    if (name == null) return;
    final p = lib.createPlaylist(name);
    if (mounted) _open(CollectionKind.playlist, id: p.id);
  }

  Future<void> _playlistMenu(Playlist pl) async {
    final lib = LibraryScope.read(context);
    final v = await showGlassMenu<String>(context, const [
      GlassMenuItem('rename', 'Rename', Icons.edit_rounded),
      GlassMenuItem('delete', 'Delete playlist', Icons.delete_outline_rounded, danger: true),
    ]);
    if (!mounted) return;
    if (v == 'rename') {
      final name = await promptText(context, title: 'Rename playlist', initial: pl.name, hint: 'Playlist name');
      if (name != null) lib.renamePlaylist(pl.id, name);
    } else if (v == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => GlassDialog(
          title: const Text('Delete playlist?'),
          content: Text('"${pl.name}" will be removed. Your songs stay in Liked Songs.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok == true) lib.deletePlaylist(pl.id);
    }
  }

  Future<void> _pickSort() async {
    final trackView = _filter != null && _filter != _Filter.playlists;
    final v = await showGlassMenu<_Sort>(context, [
      const GlassMenuItem(_Sort.recent, 'Recently added', Icons.schedule_rounded),
      const GlassMenuItem(_Sort.az, 'A to Z', Icons.sort_by_alpha_rounded),
      if (trackView) const GlassMenuItem(_Sort.artist, 'Artist', Icons.person_rounded),
    ]);
    if (v != null && mounted) setState(() => _sort = v);
  }

  String get _sortLabel => switch (_sort) {
        _Sort.recent => 'Recently added',
        _Sort.az => 'A to Z',
        _Sort.artist => 'Artist',
      };

  void _setFilter(_Filter? f) {
    setState(() {
      _filter = _filter == f ? null : f;
      final trackView = _filter != null && _filter != _Filter.playlists;
      if (!trackView && _sort == _Sort.artist) _sort = _Sort.recent;
    });
  }

  // ---------- data ----------

  String get _query => _q.text.trim().toLowerCase();

  List<_Entry> _entries(LibraryController lib) {
    final out = <_Entry>[];
    final q = _query;
    if (_filter == null) {
      out.add(_Entry(
        title: 'Liked Songs',
        subtitle: 'Playlist • ${plural(lib.liked.length, 'song')}',
        tracks: lib.liked,
        kind: CollectionKind.liked,
        icon: Icons.favorite_rounded,
        colors: [Theme.of(context).colorScheme.primary, const Color(0xFF3B2DB5)],
      ));
      out.add(_Entry(
        title: 'Recently played',
        subtitle: 'History • ${plural(lib.recents.length, 'song')}',
        tracks: lib.recents,
        kind: CollectionKind.recents,
        icon: Icons.history_rounded,
        colors: const [Color(0xFF0D7377), Color(0xFF14274E)],
      ));
      if (Downloads.I.supported) {
        final d = Downloads.I;
        out.add(_Entry(
          title: 'Downloads',
          subtitle: d.queuedCount > 0
              ? (d.waiting ?? 'Downloading ${plural(d.queuedCount, 'song')}…')
              : (d.count == 0 ? 'Play without internet' : 'Offline • ${plural(d.count, 'song')} · ${Downloads.fmt(d.totalBytes)}'),
          tracks: d.tracks,
          kind: CollectionKind.downloads,
          icon: Icons.download_done_rounded,
          colors: const [Color(0xFF1E8E5A), Color(0xFF14274E)],
        ));
      }
    }
    var pls = [...lib.playlists];
    if (_sort == _Sort.az) pls.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final p in pls) {
      out.add(_Entry(
        title: p.name,
        subtitle: 'Playlist • ${plural(p.tracks.length, 'song')}',
        tracks: p.tracks,
        kind: CollectionKind.playlist,
        playlist: p,
      ));
    }
    if (q.isNotEmpty) return out.where((e) => e.title.toLowerCase().contains(q)).toList();
    return out;
  }

  List<Track> _tracks(LibraryController lib) {
    final src = switch (_filter) {
      _Filter.liked => lib.liked,
      _Filter.recent => lib.recents,
      _ => Downloads.I.tracks,
    };
    var list = [...src];
    final q = _query;
    if (q.isNotEmpty) {
      list = list.where((t) => t.title.toLowerCase().contains(q) || t.author.toLowerCase().contains(q)).toList();
    }
    if (_sort == _Sort.az) {
      list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    } else if (_sort == _Sort.artist) {
      list.sort((a, b) {
        final c = a.author.toLowerCase().compareTo(b.author.toLowerCase());
        return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }
    return list;
  }

  // ---------- pieces ----------

  Widget _header() {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 10, 6),
      child: Row(
        children: [
          Expanded(
            child: Text('Library', style: tt.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6)),
          ),
          _HeaderIcon(icon: Icons.add_rounded, onTap: _create),
          _HeaderIcon(
            icon: _searching ? Icons.close_rounded : Icons.search_rounded,
            onTap: () => setState(() {
              _searching = !_searching;
              if (!_searching) _q.clear();
            }),
          ),
        ],
      ),
    );
  }

  Widget _searchField() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: TextField(
        controller: _q,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: _filter == null || _filter == _Filter.playlists ? 'Search playlists' : 'Search songs',
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: AppTheme.ink(0.08),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          hintStyle: TextStyle(color: cs.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _chips() {
    const labels = {
      _Filter.playlists: 'Playlists',
      _Filter.liked: 'Liked',
      _Filter.recent: 'Recent',
      _Filter.downloaded: 'Downloaded',
    };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Row(
        children: [
          for (final f in _Filter.values)
            if (f != _Filter.downloaded || Downloads.I.supported)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _FilterChip(label: labels[f]!, selected: _filter == f, onTap: () => _setFilter(f)),
              ),
        ],
      ),
    );
  }

  Widget _controls() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Row(
        children: [
          GlassPanel(
            interactive: true,
            radius: 22,
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Row(
                children: [
                  _ViewButton(icon: Icons.view_list_rounded, selected: !_grid, onTap: () => _setGrid(false)),
                  _ViewButton(icon: Icons.grid_view_rounded, selected: _grid, onTap: () => _setGrid(true)),
                ],
              ),
            ),
          ),
          Container(width: 1, height: 24, margin: const EdgeInsets.symmetric(horizontal: 14), color: AppTheme.ink(0.15)),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _pickSort,
            child: Row(
              children: [
                Text(_sortLabel, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                Icon(Icons.arrow_drop_down_rounded, color: cs.onSurface),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _entryCover(_Entry e, double radius) {
    if (e.icon != null) return _IconCover(icon: e.icon!, colors: e.colors!, radius: radius);
    return _PlaylistCover(tracks: e.tracks, radius: radius);
  }

  void _openEntry(_Entry e) => _open(e.kind, id: e.playlist?.id);

  List<Widget> _entryViews(LibraryController lib) {
    final entries = _entries(lib);
    if (_grid) {
      return [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          mainAxisSpacing: 18,
          crossAxisSpacing: 16,
          childAspectRatio: 0.76,
          children: [
            for (final e in entries)
              _GridCard(
                cover: _entryCover(e, 18),
                title: e.title,
                subtitle: e.subtitle,
                onTap: () => _openEntry(e),
                onLongPress: e.playlist == null ? null : () => _playlistMenu(e.playlist!),
              ),
            if (_query.isEmpty) _NewCard(onTap: _create),
          ],
        ),
      ];
    }
    return [
      for (final e in entries)
        _ListRow(
          cover: _entryCover(e, 8),
          title: e.title,
          subtitle: e.subtitle,
          onTap: () => _openEntry(e),
          onMore: e.playlist == null ? null : () => _playlistMenu(e.playlist!),
        ),
      if (_query.isEmpty)
        _ListRow(
          cover: Container(
            decoration: BoxDecoration(
              color: AppTheme.ink(0.06),
              border: Border.all(color: AppTheme.ink(0.14)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.add_rounded, color: Theme.of(context).colorScheme.primary),
          ),
          title: 'New playlist',
          subtitle: 'Group your favourite songs',
          onTap: _create,
        ),
    ];
  }

  List<Widget> _trackViews(LibraryController lib) {
    final tracks = _tracks(lib);
    final c = PlayerScope.of(context);
    if (tracks.isEmpty) {
      final msg = _query.isNotEmpty
          ? 'Nothing found'
          : switch (_filter) {
              _Filter.liked => 'Songs you like will show up here',
              _Filter.recent => 'Songs you play will show up here',
              _ => 'Downloaded songs will show up here',
            };
      return [_Empty(icon: Icons.music_off_rounded, text: msg)];
    }
    if (_grid) {
      return [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          mainAxisSpacing: 18,
          crossAxisSpacing: 16,
          childAspectRatio: 0.76,
          children: [
            for (var i = 0; i < tracks.length; i++)
              _GridCard(
                cover: Artwork(url: tracks[i].thumb, radius: 18),
                title: tracks[i].title,
                subtitle: tracks[i].author,
                onTap: () => c.playFrom(tracks, i),
                onLongPress: () => showTrackMenu(context, tracks[i]),
              ),
          ],
        ),
      ];
    }
    return [
      for (var i = 0; i < tracks.length; i++)
        TrackTile(
          track: tracks[i],
          isCurrent: c.current?.id == tracks[i].id,
          onTap: () => c.playFrom(tracks, i),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context);
    final trackView = _filter != null && _filter != _Filter.playlists;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Downloads.I,
          builder: (context, _) => ListView(
            padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              _header(),
              if (_searching) _searchField(),
              _chips(),
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Divider(height: 1, thickness: 1, color: AppTheme.ink(0.08)),
              ),
              _controls(),
              ...(trackView ? _trackViews(lib) : _entryViews(lib)),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Pressable(
        scale: 0.88,
        onTap: onTap,
        child: GlassPanel(
          interactive: true,
          radius: 24,
          child: SizedBox(width: 48, height: 48, child: Center(child: Icon(icon, size: 26))),
        ),
      ),
    );
  }
}

/// Pill that filters the library. A selected pill is outlined and shows a close mark.
class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.92,
      onTap: onTap,
      child: GlassPanel(
        interactive: true,
        radius: 22,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: selected ? cs.primary.withValues(alpha: 0.35) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                const Icon(Icons.close_rounded, size: 17),
                const SizedBox(width: 6),
              ],
              Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

/// List / grid switch: the selected side is a light pill.
class _ViewButton extends StatelessWidget {
  const _ViewButton({required this.icon, required this.selected, required this.onTap});

  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 42,
        height: 32,
        decoration: BoxDecoration(
          color: selected ? cs.onSurface : Colors.transparent,
          borderRadius: BorderRadius.circular(17),
        ),
        child: Icon(icon, size: 19, color: selected ? cs.surface : cs.onSurfaceVariant),
      ),
    );
  }
}

/// List row with a thin divider under it.
class _ListRow extends StatelessWidget {
  const _ListRow({required this.cover, required this.title, required this.subtitle, required this.onTap, this.onMore});

  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Pressable(
      scale: 0.98,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.ink(0.07))),
        ),
        child: Row(
          children: [
            SizedBox(width: 64, height: 64, child: cover),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            if (onMore != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onMore,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(Icons.more_vert_rounded, color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GridCard extends StatelessWidget {
  const _GridCard({required this.cover, required this.title, required this.subtitle, required this.onTap, this.onLongPress});

  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Pressable(
      scale: 0.96,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(aspectRatio: 1, child: cover),
          const SizedBox(height: 10),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// The "New playlist" card at the end of the grid.
class _NewCard extends StatelessWidget {
  const _NewCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _GridCard(
      cover: Container(
        decoration: BoxDecoration(
          color: AppTheme.ink(0.05),
          border: Border.all(color: AppTheme.ink(0.14), width: 1.5),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Icon(Icons.add_rounded, size: 40, color: cs.primary),
      ),
      title: 'New playlist',
      subtitle: 'Group your favourites',
      onTap: onTap,
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 60, 24, 0),
      child: Column(
        children: [
          Icon(icon, size: 44, color: cs.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _IconCover extends StatelessWidget {
  const _IconCover({required this.icon, required this.colors, required this.radius});

  final IconData icon;
  final List<Color> colors;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Icon(icon, color: Colors.white),
    );
  }
}

/// Artwork of a playlist: a 2x2 collage with 4+ songs, the first song's art with fewer, an icon if empty.
class _PlaylistCover extends StatelessWidget {
  const _PlaylistCover({required this.tracks, required this.radius});

  final List<Track> tracks;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (tracks.isEmpty) {
      return _IconCover(
        icon: Icons.queue_music_rounded,
        colors: [cs.surfaceContainerHighest, const Color(0xFF1E1E28)],
        radius: radius,
      );
    }
    if (tracks.length < 4) return Artwork(url: tracks.first.thumb, radius: radius);
    Widget cell(int i) => Expanded(child: Artwork(url: tracks[i].thumb, radius: 0));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Column(
        children: [
          Expanded(child: Row(children: [cell(0), cell(1)])),
          Expanded(child: Row(children: [cell(2), cell(3)])),
        ],
      ),
    );
  }
}

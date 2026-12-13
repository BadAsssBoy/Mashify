import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';
import 'package:flutter/services.dart';

import '../core/music_filter.dart';
import '../models/track.dart';
import '../services/artist_images.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/track_menu.dart';
import '../widgets/track_tile.dart';

/// Live search: results appear as you type; scrolling down loads more.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> with AutomaticKeepAliveClientMixin {
  static const _browse = <(String, String, Color, IconData)>[
    ('Trending', 'bangla top songs', Color(0xFFE8115B), Icons.whatshot_rounded),
    ('New releases', 'new bangla songs 2026', Color(0xFF1E8E5A), Icons.fiber_new_rounded),
    ('Lo-fi', 'lofi chill beats', Color(0xFF5038A0), Icons.nights_stay_rounded),
    ('Bollywood', 'bollywood hits', Color(0xFFDC148C), Icons.theaters_rounded),
    ('Coke Studio', 'coke studio bangla', Color(0xFFBA5D07), Icons.mic_rounded),
    ('Acoustic', 'acoustic chill songs', Color(0xFF0D7377), Icons.music_note_rounded),
    ('Workout', 'workout music', Color(0xFF8D67AB), Icons.fitness_center_rounded),
    ('Old is gold', 'old bangla songs hits', Color(0xFF477D95), Icons.album_rounded),
    ('Hip-hop', 'hip hop top songs', Color(0xFFBC5900), Icons.headphones_rounded),
    ('Pop', 'pop hits', Color(0xFF1E3264), Icons.queue_music_rounded),
    ('Romantic', 'romantic songs', Color(0xFFB02A4A), Icons.favorite_rounded),
    ('Party', 'party songs', Color(0xFFE13300), Icons.celebration_rounded),
  ];

  /// Quick artist searches (initials on a gradient, so no images need loading).
  static const _artists = <String>[
    'Arijit Singh',
    'Tahsan',
    'Habib Wahid',
    'Arnob',
    'Minar Rahman',
    'Anuv Jain',
    'Atif Aslam',
    'Kishore Kumar',
    'Ed Sheeran',
    'Eminem',
    'Taylor Swift',
    'The Weeknd',
  ];
  static const _artistColors = <Color>[
    Color(0xFFE8115B),
    Color(0xFF5038A0),
    Color(0xFF0D7377),
    Color(0xFFBA5D07),
    Color(0xFF1E3264),
    Color(0xFFB02A4A),
  ];

  /// Result filter: 0 all, 1 songs, 2 videos and more.
  int _mode = 0;

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  Timer? _debounce;
  int _gen = 0;
  String _query = '';
  SearchFeed? _feed;
  List<String> _suggestions = const [];
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  YtService get _yt => PlayerScope.read(context).yt;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // fetch the artist photos shortly after launch, once the home feed has started loading
    Future<void>.delayed(const Duration(seconds: 2), () => ArtistImages.warm(_artists));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.isEmpty) {
      _gen++;
      setState(() {
        _query = '';
        _mode = 0;
        _feed = null;
        _suggestions = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {});
    if (q.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 800), () => _run(q));
  }

  void _setQuery(String q) {
    _ctrl.value = TextEditingValue(text: q, selection: TextSelection.collapsed(offset: q.length));
    _debounce?.cancel();
    _focus.unfocus();
    LibraryScope.read(context).addSearch(q);
    _run(q);
  }

  Future<void> _run(String q) async {
    if (q == _query && _feed != null) return;
    final gen = ++_gen;
    setState(() {
      _query = q;
      _mode = 0;
      _loading = true;
      _error = null;
    });
    // suggestions are separate and don't wait for the results
    unawaited(_yt.suggestions(q).then((s) {
      if (mounted && gen == _gen) setState(() => _suggestions = s.where((e) => e != q).toList());
    }));
    try {
      // Android: also search YouTube Music "Songs" (released Topic audio) and list those first,
      // so a song that has an official audio release plays that version.
      final songsFuture = defaultTargetPlatform == TargetPlatform.android
          ? _yt.feed(q, priority: true, music: true).then<SearchFeed?>((f) => f, onError: (Object _) => null)
          : Future<SearchFeed?>.value(null);
      final f = await _yt.feed(q, priority: true);
      final songs = await songsFuture;
      if (songs != null) f.prepend(songs.items.take(8));
      if (!mounted || gen != _gen) return;
      setState(() => _feed = f);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      // resolve the top results in the background so a tap starts playing right away
      _yt.prefetchLater(f.items.take(4).map((t) => t.id));
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _feed = null;
        _error = e is SearchBlockedException || _yt.searchBlocked
            ? 'Google is limiting search on this network right now.\nTry mobile data or wait a few minutes.\nSongs you already see can still play.'
            : 'Couldn\'t load results. Check your connection.';
      });
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 700) _loadMore();
  }

  Future<void> _loadMore() async {
    final f = _feed;
    if (f == null || _loadingMore || f.exhausted) return;
    final gen = _gen;
    setState(() => _loadingMore = true);
    await f.more();
    if (mounted && gen == _gen) setState(() => _loadingMore = false);
  }

  List<Track> _visible() {
    final all = _feed?.items ?? const <Track>[];
    switch (_mode) {
      case 1:
        return all.where(MusicFilter.isSingleSong).toList();
      case 2:
        return all.where((t) => !MusicFilter.isSingleSong(t)).toList();
      default:
        return all;
    }
  }

  /// Autoplay from search: load the next page and hand back the list in the current filter.
  Future<List<Track>> _moreResults() async {
    final f = _feed;
    if (f == null || f.exhausted) return const [];
    await f.more();
    if (mounted) setState(() {});
    return _visible();
  }

  Widget _sectionTitle(String text, {Widget? trailing}) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 12, 10),
      child: Row(
        children: [
          Expanded(child: Text(text, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4))),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _filterChips() {
    const labels = ['All', 'Songs', 'Videos & more'];
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        itemCount: labels.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, k) {
          final on = _mode == k;
          return Pressable(
            scale: 0.95,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _mode = k);
              if (_scroll.hasClients) _scroll.jumpTo(0);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? const Color(0xFF1ED760) : Colors.white.withValues(alpha: 0.08),
                border: Border.all(color: on ? Colors.transparent : Colors.white.withValues(alpha: 0.14)),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(labels[k],
                  style: TextStyle(
                      fontWeight: FontWeight.w700, color: on ? Colors.black : cs.onSurface)),
            ),
          );
        },
      ),
    );
  }

  Widget _topResult(Track t, List<Track> list) {
    final c = PlayerScope.read(context);
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Pressable(
        scale: 0.98,
        onTap: () {
          _focus.unfocus();
          HapticFeedback.selectionClick();
          if (_query.isNotEmpty) LibraryScope.read(context).addSearch(_query);
          c.playFrom(list, 0, loadMore: _moreResults);
        },
        onLongPress: () => showTrackMenu(context, t),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.white.withValues(alpha: 0.14), Colors.white.withValues(alpha: 0.05)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            borderRadius: BorderRadius.circular(26),
          ),
          child: Row(
            children: [
              Artwork(url: t.thumb, fallbackUrl: t.artFallback, size: 96, radius: 18),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('TOP RESULT',
                        style: tt.labelSmall?.copyWith(
                            letterSpacing: 1.4, fontWeight: FontWeight.w800, color: const Color(0xFF1ED760))),
                    const SizedBox(height: 4),
                    Text(t.cleanTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(t.cleanArtist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(color: Colors.white70)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 50,
                height: 50,
                decoration: const BoxDecoration(color: Color(0xFF1ED760), shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 30),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _artistRow() {
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: _artists.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final name = _artists[i];
          final color = _artistColors[i % _artistColors.length];
          final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
          return Pressable(
            scale: 0.94,
            onTap: () {
              HapticFeedback.selectionClick();
              _setQuery(name);
            },
            child: SizedBox(
              width: 72,
              child: Column(
                children: [
                  _ArtistAvatar(name: name, color: color, initials: initials),
                  const SizedBox(height: 6),
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = PlayerScope.of(context);
    final lib = LibraryScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = _visible();
    final hasQuery = _ctrl.text.trim().isNotEmpty;

    Widget body;
    if (!hasQuery) {
      final hist = lib.searches.take(6).toList();
      body = CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (hist.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _sectionTitle('Recent',
                  trailing: TextButton(onPressed: lib.clearSearches, child: const Text('Clear all'))),
            ),
            SliverList.builder(
              itemCount: hist.length,
              itemBuilder: (context, k) {
                final h = hist[k];
                return Pressable(
                  scale: 0.98,
                  onTap: () => _setQuery(h),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 8, 2),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.history_rounded, size: 20, color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(h,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, size: 20, color: cs.onSurfaceVariant),
                          onPressed: () => lib.removeSearch(h),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
          SliverToBoxAdapter(child: _sectionTitle('Popular artists')),
          SliverToBoxAdapter(child: _artistRow()),
          SliverToBoxAdapter(child: _sectionTitle('Browse all')),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: 84,
              ),
              itemCount: _browse.length,
              itemBuilder: (context, i) {
                final (label, query, color, icon) = _browse[i];
                return Pressable(
                  scale: 0.97,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _setQuery(query);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color, Color.lerp(color, Colors.black, 0.5)!],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        Positioned(
                          right: -8,
                          bottom: -10,
                          child: Transform.rotate(
                            angle: 0.3,
                            child: Icon(icon, size: 66, color: Colors.white.withValues(alpha: 0.22)),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          top: 14,
                          right: 16,
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    } else if (_loading && _feed == null) {
      body = ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 8,
        itemBuilder: (_, __) => const SkeletonTile(),
      );
    } else if (_error != null) {
      body = _Message(icon: Icons.wifi_off_rounded, text: _error!);
    } else if (_feed != null && (_feed!.items.isEmpty)) {
      body = const _Message(icon: Icons.search_off_rounded, text: 'Nothing found');
    } else {
      // Header widgets first (suggestions, filters, top result), then the rest of the songs.
      final heads = <Widget>[
        if (_suggestions.isNotEmpty)
          SizedBox(
            height: 52,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, k) => ActionChip(
                label: Text(_suggestions[k]),
                onPressed: () => _setQuery(_suggestions[k]),
              ),
            ),
          ),
        _filterChips(),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 40, 20, 0),
            child: Center(child: Text('Nothing in this filter. Try All.')),
          ),
        if (items.isNotEmpty) _topResult(items.first, items),
        if (items.length > 1)
          _sectionTitle(_mode == 2 ? 'Videos & more' : 'Songs',
              trailing: TextButton.icon(
                onPressed: () => c.shufflePlay(items),
                icon: const Icon(Icons.shuffle_rounded, size: 18),
                label: const Text('Shuffle'),
              )),
      ];
      final rest = items.length > 1 ? items.sublist(1) : const <Track>[];
      body = ListView.builder(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: heads.length + rest.length + 1,
        itemBuilder: (context, i) {
          if (i < heads.length) return heads[i];
          final idx = i - heads.length;
          if (idx == rest.length) {
            // loader at the end of the list
            return (_loadingMore || (_feed != null && !_feed!.exhausted))
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                : SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom);
          }
          final v = rest[idx];
          // rows that scroll into view get their stream link resolved in the background
          _yt.prefetchLater([v.id]);
          return TrackTile(
            track: v,
            isCurrent: c.current?.id == v.id,
            onTap: () {
              _focus.unfocus();
              if (_query.isNotEmpty) LibraryScope.read(context).addSearch(_query); // save the search when a song is tapped
              c.playFrom(items, idx + 1, loadMore: _moreResults);
            },
          );
        },
      );
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Search',
                    style: tt.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: GlassPanel(
                radius: 30,
                child: SizedBox(
                height: 58,
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    Icon(Icons.search_rounded, color: Colors.white.withValues(alpha: 0.8), size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focus,
                        onChanged: _onChanged,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (v) {
                          _debounce?.cancel();
                          if (v.trim().isNotEmpty) {
                            LibraryScope.read(context).addSearch(v.trim());
                            _run(v.trim());
                          }
                        },
                        cursorColor: cs.primary,
                        decoration: InputDecoration(
                          hintText: 'Songs, artists, podcasts…',
                          hintStyle: TextStyle(color: cs.onSurfaceVariant),
                          border: InputBorder.none,
                          isCollapsed: true,
                        ),
                      ),
                    ),
                    if (_ctrl.text.isNotEmpty)
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                        onPressed: () {
                          _ctrl.clear();
                          _onChanged('');
                        },
                      )
                    else
                      const SizedBox(width: 12),
                  ],
                ),
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 32),
      child: Align(
        alignment: Alignment.topCenter,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: cs.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}


/// Round artist photo; shows initials on a gradient until (or unless) a photo is found.
class _ArtistAvatar extends StatefulWidget {
  const _ArtistAvatar({required this.name, required this.color, required this.initials});

  final String name;
  final Color color;
  final String initials;

  @override
  State<_ArtistAvatar> createState() => _ArtistAvatarState();
}

class _ArtistAvatarState extends State<_ArtistAvatar> {
  String? _url;

  @override
  void initState() {
    super.initState();
    _url = ArtistImages.cached(widget.name);
    if (_url == null) {
      ArtistImages.of(widget.name).then((u) {
        if (mounted && u != null) setState(() => _url = u);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return Container(
      width: 68,
      height: 68,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [widget.color, Color.lerp(widget.color, Colors.black, 0.55)!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Text(widget.initials,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: Colors.white)),
          ),
          if (url != null)
            ClipOval(
              child: CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                memCacheWidth: 200,
                fadeInDuration: const Duration(milliseconds: 200),
                errorWidget: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
        ],
      ),
    );
  }
}

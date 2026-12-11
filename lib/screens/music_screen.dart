import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../models/track.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_menu.dart';

const _kGreen = Color(0xFF1ED760);

/// Rules for what counts as a single released song (no compilations, videos or mixes).
class MusicFilter {
  static final _audioRe = RegExp(r'official audio|\(audio\)|\[audio\]|\baudio\b|lyric', caseSensitive: false);
  static final _videoishRe = RegExp(
      r'official video|music video|video song|full video|trailer|teaser|reaction|\blive\b|concert|making of|behind the scenes|interview|shorts|episode|podcast|jukebox|nonstop|mashup',
      caseSensitive: false);
  static final _compRe = RegExp(
      r'best of|top \d+|\d+\s*(best|top)|non ?stop|jukebox|collection|all songs|hit songs|top songs|hits|songs\b|playlist|album|\bmix\b|mashup|\bvol\b|part \d+|\bepisode',
      caseSensitive: false);

  static bool isAudio(Track t) => t.author.endsWith('- Topic') || _audioRe.hasMatch(t.title);

  static bool isSingleSong(Track t) {
    if (_videoishRe.hasMatch(t.title) || _compRe.hasMatch(t.title)) return false;
    final m = t.duration?.inMinutes;
    return m == null || m <= 9;
  }

  /// Searches the music catalog and keeps only single songs.
  /// Android uses the YouTube Music "Songs" filter; iOS searches "official audio" and prefers audio uploads.
  static Future<SearchFeed> search(YtService yt, String query, {bool priority = false}) {
    final native = defaultTargetPlatform == TargetPlatform.android;
    return yt.feed(native ? query : '$query official audio', priority: priority, music: true);
  }

  static List<Track> clean(List<Track> items) {
    final native = defaultTargetPlatform == TargetPlatform.android;
    var all = items.where(isSingleSong).toList();
    if (!native) {
      final strict = all.where(isAudio).toList();
      if (strict.length >= 4) all = strict;
    }
    return all;
  }
}

/// The Music tab: its own sections, its own cache and its own feed.
/// It shares nothing with the All tab except the header that switches between them.
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, required this.header});

  /// The top row (switcher + search) supplied by Home.
  final Widget header;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  /// (title, [queries]). Index 0 feeds the featured release and the "Top songs" chart.
  static const _sections = <(String, List<String>)>[
    ('New releases', ['new bangla songs', 'bangla new song', 'new songs']),
    ('Bangladeshi', ['bangladeshi songs', 'bangladesh new song', 'bangladeshi band songs']),
    ('Bollywood', ['bollywood new songs', 'arijit singh songs', 'hindi songs']),
    ('Coke Studio', ['coke studio bangla', 'coke studio songs']),
    ('Lo-fi', ['lofi songs', 'chill songs']),
    ('Classics', ['old bangla songs', 'kishore kumar songs', 'evergreen hindi songs']),
    ('English pop', ['english pop songs', 'ed sheeran songs']),
    ('Hip-hop', ['hip hop songs', 'eminem songs']),
    ('Acoustic', ['acoustic songs', 'unplugged songs']),
  ];
  static const _feedQuery = 'new songs';
  static const _ttl = Duration(hours: 8);

  static String _key(int i) => 'music3:${_sections[i].$1}';
  static const _feedKey = 'music3:__feed';

  final _scroll = ScrollController();
  final Map<int, List<Track>> _data = {};
  final Set<int> _failed = {}, _requested = {};
  int _gen = 0;
  int _forceGen = -1;

  SearchFeed? _feed;
  List<Track> _feedCached = const [];
  bool _feedRequested = false, _feedLoading = false, _feedFailed = false;

  YtService get _yt => PlayerScope.read(context).yt;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final cache = LibraryScope.read(context).homeCache;
    for (var i = 0; i < _sections.length; i++) {
      final c = cache[_key(i)];
      if (c != null && c.isNotEmpty) _data[i] = c;
    }
    _feedCached = cache[_feedKey] ?? const [];
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _ensure(int i) {
    if (_requested.add(i)) _load(i, _gen);
  }

  Future<void> _load(int i, int gen) async {
    final lib = LibraryScope.read(context);
    final key = _key(i);
    final age = lib.homeAge(key);
    if (_forceGen != gen && _data[i] != null && age != null && age < _ttl) return;
    List<Track>? result;
    for (final q in _sections[i].$2.take(2)) {
      if (_yt.searchBlocked) break;
      try {
        final f = await MusicFilter.search(_yt, q);
        final songs = MusicFilter.clean(f.items);
        debugPrint('[Mashify] music "$q" -> ${f.items.length} raw, ${songs.length} songs: '
            '${f.items.take(3).map((t) => '${t.cleanTitle} (${t.author})').join(' | ')}');
        if (songs.length >= 3) {
          result = songs.take(15).toList();
          break;
        }
      } catch (e) {
        debugPrint('[Mashify] music "$q" failed: ${e.toString().split('\n').first}');
      }
    }
    if (!mounted || gen != _gen) return;
    final ok = result;
    if (ok != null) {
      lib.saveHome(key, ok);
      if (i < 2 && !_yt.searchBlocked) {
        for (final t in ok.take(2)) {
          _yt.prefetch(t.id); // start resolving so playback begins right away
        }
      }
    }
    setState(() {
      if (ok == null) {
        if (_data[i] == null) _failed.add(i);
      } else {
        _failed.remove(i);
        _data[i] = ok;
      }
    });
  }

  void _ensureFeed() {
    if (_feedRequested) return;
    _feedRequested = true;
    _loadFeed(_gen);
  }

  Future<void> _loadFeed(int gen) async {
    if (_yt.searchBlocked) {
      if (mounted) setState(() => _feedFailed = true);
      return;
    }
    try {
      final f = await MusicFilter.search(_yt, _feedQuery);
      if (!mounted || gen != _gen) return;
      LibraryScope.read(context).saveHome(_feedKey, MusicFilter.clean(f.items).take(20).toList());
      setState(() {
        _feed = f;
        _feedFailed = false;
      });
    } catch (e) {
      debugPrint('[Mashify] music feed failed: ${e.toString().split('\n').first}');
      if (mounted && gen == _gen) setState(() => _feedFailed = true);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 700) {
      if (_feed == null) {
        _ensureFeed();
      } else {
        _loadMore();
      }
    }
  }

  Future<void> _loadMore() async {
    final f = _feed;
    if (f == null || _feedLoading || f.exhausted) return;
    setState(() => _feedLoading = true);
    await f.more();
    if (mounted) setState(() => _feedLoading = false);
  }

  Future<void> _refresh() async {
    _gen++;
    _forceGen = _gen;
    setState(() {
      _requested.clear();
      _failed.clear();
      _feed = null;
      _feedRequested = false;
      _feedFailed = false;
    });
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  void _seeAll(int i) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MusicCategoryScreen(title: _sections[i].$1, queries: _sections[i].$2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final tt = Theme.of(context).textTheme;
    final rawFeed = _feed != null ? MusicFilter.clean(_feed!.items) : _feedCached;

    return Stack(
      children: [
        Positioned(
          top: -160,
          left: -80,
          right: -80,
          child: IgnorePointer(
            child: Container(
              height: 420,
              decoration: BoxDecoration(
                gradient: RadialGradient(colors: [_kGreen.withValues(alpha: 0.22), Colors.transparent]),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          onRefresh: _refresh,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: widget.header),
              SliverToBoxAdapter(
                child: _OnFirst(
                  key: ValueKey('top$_gen'),
                  onFirst: () => _ensure(0),
                  child: _top(c),
                ),
              ),
              for (var i = 1; i < _sections.length; i++)
                if (!_failed.contains(i))
                  SliverToBoxAdapter(
                    child: _OnFirst(
                      key: ValueKey('sec$_gen-$i'),
                      onFirst: () => _ensure(i),
                      child: i.isOdd
                          ? _Shelf(
                              title: _sections[i].$1,
                              tracks: _data[i],
                              currentId: c.current?.id,
                              onPlay: (idx) => c.playFrom(_data[i]!, idx),
                              onSeeAll: _data[i] == null ? null : () => _seeAll(i),
                            )
                          : _Chart(
                              title: _sections[i].$1,
                              tracks: _data[i],
                              currentId: c.current?.id,
                              onPlay: (idx) => c.playFrom(_data[i]!, idx),
                              onSeeAll: _data[i] == null ? null : () => _seeAll(i),
                            ),
                    ),
                  ),
              SliverToBoxAdapter(
                child: _OnFirst(
                  key: ValueKey('feed$_gen'),
                  onFirst: _ensureFeed,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 30, 20, 8),
                    child: Text('More new music',
                        style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                  ),
                ),
              ),
              if (rawFeed.isEmpty && !_feedFailed)
                SliverList.builder(
                  itemCount: 4,
                  itemBuilder: (_, __) => const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                    child: _Shimmer(height: 52, radius: 10),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: rawFeed.length,
                  itemBuilder: (context, i) => _SongRow(
                    track: rawFeed[i],
                    isCurrent: c.current?.id == rawFeed[i].id,
                    onTap: () => c.playFrom(rawFeed, i),
                  ),
                ),
              if (_feedFailed)
                SliverToBoxAdapter(
                  child: Center(
                    child: TextButton.icon(
                      onPressed: () {
                        setState(() => _feedFailed = false);
                        _loadFeed(_gen);
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Couldn\'t load. Tap to retry'),
                    ),
                  ),
                ),
              if (_feedLoading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  ),
                ),
              SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _top(PlayerController c) {
    if (_failed.contains(0)) return const SizedBox.shrink();
    final list = _data[0];
    if (list == null || list.isEmpty) {
      return const Padding(padding: EdgeInsets.fromLTRB(16, 18, 16, 0), child: _Shimmer(height: 320, radius: 26));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Hero(
          track: list.first,
          isCurrent: c.current?.id == list.first.id,
          onTap: () => c.playFrom(list, 0),
        ),
        _Chart(
          title: 'Top songs',
          tracks: list.skip(1).toList(),
          currentId: c.current?.id,
          onPlay: (idx) => c.playFrom(list, idx + 1),
          onSeeAll: () => _seeAll(0),
        ),
      ],
    );
  }
}

/// "Show all" for a Music section: every single song for the query, with infinite scroll.
class MusicCategoryScreen extends StatefulWidget {
  const MusicCategoryScreen({super.key, required this.title, required this.queries});

  final String title;
  final List<String> queries;

  @override
  State<MusicCategoryScreen> createState() => _MusicCategoryScreenState();
}

class _MusicCategoryScreenState extends State<MusicCategoryScreen> {
  final _scroll = ScrollController();
  SearchFeed? _feed;
  bool _loading = true, _loadingMore = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.pixels > _scroll.position.maxScrollExtent - 700) _more();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<Track> get _songs => _feed == null ? const [] : MusicFilter.clean(_feed!.items);

  Future<void> _load() async {
    final yt = PlayerScope.read(context).yt;
    setState(() {
      _loading = true;
      _failed = false;
    });
    SearchFeed? feed;
    for (final q in widget.queries) {
      try {
        final f = await MusicFilter.search(yt, q, priority: true);
        if (MusicFilter.clean(f.items).length >= 3) {
          feed = f;
          break;
        }
      } catch (_) {/* try the next query */}
    }
    if (!mounted) return;
    setState(() {
      _feed = feed;
      _failed = feed == null;
      _loading = false;
    });
    // Filtering removes compilations, so pull more pages until the list is long enough
    for (var n = 0; n < 3 && mounted && _songs.length < 15 && !(_feed?.exhausted ?? true); n++) {
      await _more();
    }
  }

  Future<void> _more() async {
    final f = _feed;
    if (f == null || _loadingMore || f.exhausted) return;
    setState(() => _loadingMore = true);
    await f.more();
    if (mounted) setState(() => _loadingMore = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = _songs;

    return Scaffold(
      bottomNavigationBar: c.current == null
          ? null
          : const SafeArea(
              top: false,
              child: Padding(padding: EdgeInsets.fromLTRB(10, 0, 10, 10), child: MiniPlayer()),
            ),
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverAppBar(pinned: true, backgroundColor: Colors.transparent, title: Text(widget.title)),
          if (items.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => c.shufflePlay(items),
                      icon: const Icon(Icons.shuffle_rounded),
                      label: const Text('Shuffle'),
                    ),
                    const Spacer(),
                    Pressable(
                      scale: 0.92,
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        c.playFrom(items, 0);
                      },
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: const BoxDecoration(color: _kGreen, shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow_rounded, size: 34, color: Colors.black),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_loading)
            SliverList.builder(
              itemCount: 8,
              itemBuilder: (_, __) => const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                child: _Shimmer(height: 52, radius: 10),
              ),
            )
          else if (_failed)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Column(children: [
                  Icon(Icons.wifi_off_rounded, size: 48, color: cs.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text('Couldn\'t load songs', style: tt.titleMedium),
                  const SizedBox(height: 12),
                  FilledButton.tonal(onPressed: _load, child: const Text('Retry')),
                ]),
              ),
            )
          else
            SliverList.builder(
              itemCount: items.length,
              itemBuilder: (context, i) => _SongRow(
                rank: i + 1,
                track: items[i],
                isCurrent: c.current?.id == items[i].id,
                onTap: () => c.playFrom(items, i),
              ),
            ),
          if (_loadingMore || (_feed != null && !_feed!.exhausted && !_loading))
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator.adaptive()),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

/// Runs a callback once, the first time it is built (lazy load).
class _OnFirst extends StatefulWidget {
  const _OnFirst({super.key, required this.onFirst, required this.child});

  final VoidCallback onFirst;
  final Widget child;

  @override
  State<_OnFirst> createState() => _OnFirstState();
}

class _OnFirstState extends State<_OnFirst> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFirst();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Placeholder block shown while something loads.
class _Shimmer extends StatelessWidget {
  const _Shimmer({required this.height, this.width, this.radius = 16});
  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(radius),
        ),
      );
}

/// Featured release: blurred cover as the backdrop, sharp cover on top.
class _Hero extends StatelessWidget {
  const _Hero({required this.track, required this.isCurrent, required this.onTap});
  final Track track;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
      child: Pressable(
        scale: 0.98,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        onLongPress: () => showTrackMenu(context, track),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: SizedBox(
            height: 320,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: CachedNetworkImage(imageUrl: track.thumb, fit: BoxFit.cover),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: 0.15), Colors.black.withValues(alpha: 0.75)],
                    ),
                  ),
                ),
                Align(
                  alignment: const Alignment(0, -0.55),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 28, offset: const Offset(0, 12)),
                      ],
                    ),
                    child: Artwork(url: track.thumb, fallbackUrl: track.artFallback, size: 160, radius: 16),
                  ),
                ),
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 16,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('FEATURED RELEASE',
                                style: tt.labelSmall?.copyWith(
                                    letterSpacing: 1.4, fontWeight: FontWeight.w800, color: Colors.white70)),
                            const SizedBox(height: 4),
                            Text(track.cleanTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: Colors.white)),
                            Text(track.cleanArtist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.bodyMedium?.copyWith(color: Colors.white70)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        width: 54,
                        height: 54,
                        decoration: const BoxDecoration(color: _kGreen, shape: BoxShape.circle),
                        child: Icon(isCurrent ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                            color: Colors.black, size: 32),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Section title with an optional "Show all" action.
class _Header extends StatelessWidget {
  const _Header({required this.title, this.onSeeAll});
  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          ),
          if (onSeeAll != null)
            TextButton(
              onPressed: onSeeAll,
              child: const Text('Show all', style: TextStyle(color: Colors.white60, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

/// One song row, optionally with a rank number.
class _SongRow extends StatelessWidget {
  const _SongRow({required this.track, required this.isCurrent, required this.onTap, this.rank});
  final Track track;
  final bool isCurrent;
  final VoidCallback onTap;
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Pressable(
      scale: 0.98,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      onLongPress: () => showTrackMenu(context, track),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: Row(
          children: [
            if (rank != null)
              SizedBox(
                width: 28,
                child: Text('$rank',
                    style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800, color: isCurrent ? _kGreen : Colors.white54)),
              ),
            Artwork(url: track.thumb, size: 52, radius: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(track.cleanTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700, color: isCurrent ? _kGreen : Colors.white)),
                  const SizedBox(height: 2),
                  Text(track.cleanArtist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(color: Colors.white60)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(formatDuration(track.duration), style: tt.bodySmall?.copyWith(color: Colors.white54)),
          ],
        ),
      ),
    );
  }
}

/// Ranked list (1-5) of songs.
class _Chart extends StatelessWidget {
  const _Chart({
    required this.title,
    required this.tracks,
    required this.currentId,
    required this.onPlay,
    this.onSeeAll,
  });
  final String title;
  final List<Track>? tracks;
  final String? currentId;
  final void Function(int index) onPlay;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final list = tracks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Header(title: title, onSeeAll: onSeeAll),
        if (list == null)
          for (var i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              child: _Shimmer(height: 52, radius: 10),
            )
        else
          for (var i = 0; i < list.length && i < 5; i++)
            _SongRow(
              rank: i + 1,
              track: list[i],
              isCurrent: currentId == list[i].id,
              onTap: () => onPlay(i),
            ),
      ],
    );
  }
}

/// Horizontal shelf of big square covers.
class _Shelf extends StatelessWidget {
  const _Shelf({
    required this.title,
    required this.tracks,
    required this.currentId,
    required this.onPlay,
    this.onSeeAll,
  });
  final String title;
  final List<Track>? tracks;
  final String? currentId;
  final void Function(int index) onPlay;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final list = tracks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Header(title: title, onSeeAll: onSeeAll),
        SizedBox(
          height: 244,
          child: list == null
              ? ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: 3,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, __) => const _Shimmer(height: 200, width: 176, radius: 18),
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, i) {
                    final t = list[i];
                    final cur = currentId == t.id;
                    return Listener(
                      onPointerDown: (_) => PlayerScope.read(context).yt.prefetch(t.id),
                      child: Pressable(
                        scale: 0.96,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onPlay(i);
                        },
                        onLongPress: () => showTrackMenu(context, t),
                        child: SizedBox(
                          width: 176,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                children: [
                                  Artwork(url: t.thumb, fallbackUrl: t.artFallback, size: 176, radius: 18),
                                  Positioned(
                                    right: 8,
                                    bottom: 8,
                                    child: Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: _kGreen,
                                        shape: BoxShape.circle,
                                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 10)],
                                      ),
                                      child: Icon(cur ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
                                          color: Colors.black, size: 24),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(t.cleanTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800, color: cur ? _kGreen : Colors.white)),
                              const SizedBox(height: 2),
                              Text(t.cleanArtist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.bodySmall?.copyWith(color: Colors.white60)),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

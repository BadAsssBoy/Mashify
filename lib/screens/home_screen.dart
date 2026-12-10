import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';
import '../widgets/rgb_pill.dart';
import 'package:flutter/services.dart';

import '../models/track.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/section_row.dart';
import '../widgets/track_tile.dart';
import 'category_screen.dart';
import 'collection_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onSearchTap});

  final VoidCallback onSearchTap;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with AutomaticKeepAliveClientMixin {
  /// (title, [search queries]): if the first fails, the next is tried.
  /// If all fail, the section hides itself.
  static const _sections = <(String, List<String>)>[
    ('Trending now', ['bangla top songs', 'new bangla songs', 'bangla gaan']),
    ('Bangladeshi Music', ['bangladeshi songs', 'bangladesh new song', 'bangladeshi band songs', 'dhallywood songs', 'bd top songs']),
    ('Lo-fi & chill', ['lofi songs', 'lofi hip hop', 'chill songs', 'relaxing music']),
    ('Bollywood hits', ['bollywood hits', 'hindi top songs', 'arijit singh songs']),
    ('Coke Studio', ['coke studio bangla', 'coke studio songs']),
    ('Acoustic vibes', ['acoustic songs', 'unplugged songs', 'acoustic cover']),
    ('Workout fuel', ['workout songs', 'gym songs', 'motivation songs']),
    ('Old is gold', ['old bangla songs', 'purano bangla gaan', 'evergreen hindi songs', 'kishore kumar songs']),
    ('Hip-hop', ['hip hop songs', 'rap songs', 'eminem songs', 'drake songs']),
    ('Pop hits', ['pop songs', 'english songs', 'top english songs', 'ed sheeran songs']),
    ('Party mode', ['party songs', 'dance songs', 'dj songs', 'club songs']),
  ];

  static const _discoverQuery = 'new songs';
  static const _discoverKey = '__discover';

  final _scroll = ScrollController();
  // All / Music: the data for the two tabs is kept separately
  bool _music = false;
  final Map<int, List<Track>> _dataAll = {}, _dataMusic = {};
  final Set<int> _failedAll = {}, _failedMusic = {};
  final Map<int, String> _usedAll = {}, _usedMusic = {};
  final Set<int> _reqAll = {}, _reqMusic = {}; // which sections have started loading
  Map<int, List<Track>> get _data => _music ? _dataMusic : _dataAll;
  Set<int> get _failed => _music ? _failedMusic : _failedAll;
  Map<int, String> get _usedQuery => _music ? _usedMusic : _usedAll;
  Set<int> get _requested => _music ? _reqMusic : _reqAll;

  bool _feedRequested = false;
  List<Track> _feedCached = const [];

  SearchFeed? _feed;
  bool _feedLoading = false;
  bool _feedFailed = false;
  int _gen = 0; // on refresh, discard old results
  int _feedGen = 0; // on tab switch / refresh, discard old feed results
  int _forceGen = -1; // on pull-to-refresh, ignore the cache TTL
  static const _ttl = Duration(hours: 8);

  @override
  bool get wantKeepAlive => true;

  YtService get _yt => PlayerScope.read(context).yt;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Show the previous songs immediately; new ones load in the background
    final cache = LibraryScope.read(context).homeCache;
    for (var i = 0; i < _sections.length; i++) {
      final c = cache[_key(i, false)];
      if (c != null && c.isNotEmpty) _dataAll[i] = c;
      final m = cache[_key(i, true)];
      if (m != null && m.isNotEmpty) _dataMusic[i] = m;
    }
    _feedCached = cache[_feedKey] ?? const [];
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Sections load lazily when they scroll into view, so Home opens fast.
  void _ensure(int i) {
    if (_requested.add(i)) _loadSection(i, _gen, _music);
  }

  void _ensureFeed() {
    if (_feedRequested) return;
    _feedRequested = true;
    _loadFeed(_feedGen, _music);
  }

  String _key(int i, bool music) => music ? 'mm2:${_sections[i].$1}' : _sections[i].$1;
  String get _feedKey => _music ? '${_discoverKey}MM2' : _discoverKey;

  /// All <-> Music
  void _setMode(bool music) {
    if (_music == music) return;
    HapticFeedback.selectionClick();
    setState(() {
      _music = music;
      _feedGen++;
      _feedRequested = false;
      _feed = null;
      _feedFailed = false;
      _feedLoading = false;
      _feedCached = LibraryScope.read(context).homeCache[_feedKey] ?? const [];
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  // ---- Music tab: only audio releases (Topic channel / Official Audio / Lyric) ----
  static final _audioRe = RegExp(r'official audio|\(audio\)|\[audio\]|\baudio\b|lyric', caseSensitive: false);
  static final _videoishRe = RegExp(
      r'official video|music video|video song|full video|trailer|teaser|reaction|\blive\b|concert|making of|behind the scenes|interview|shorts|episode|podcast|jukebox|nonstop|mashup',
      caseSensitive: false);
  static bool _isAudio(Track t) => t.author.endsWith('- Topic') || _audioRe.hasMatch(t.title);
  static bool _isVideoish(Track t) => _videoishRe.hasMatch(t.title);

  /// Compilation / album / playlist style videos: the Music tab wants single songs, not collections.
  static final _compRe = RegExp(
      r'best of|top \d+|\d+\s*(best|top)|non ?stop|jukebox|collection|all songs|hit songs|top songs|hits|songs\b|playlist|album|\bmix\b|mashup|\bvol\b|part \d+|\bepisode',
      caseSensitive: false);
  static bool _isSingleSong(Track t) {
    if (_isVideoish(t) || _compRe.hasMatch(t.title)) return false;
    final m = t.duration?.inMinutes;
    return m == null || m <= 9;
  }

  /// Pull to refresh
  Future<void> _refresh() async {
    _gen++;
    _forceGen = _gen;
    _feedGen++;
    setState(() {
      _requested.clear();
      _feedRequested = false;
      _failed.clear();
      _feed = null;
      _feedFailed = false;
    });
    // sections get a new key, so they reload on their own
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  /// Song-length videos first (no mixes/live); if too few, show everything.
  /// In the Music tab: search with "official audio" and keep only audio releases.
  Future<List<Track>> _fetch(String query, bool music) async {
    // Android: YouTube Music "Songs" search (Topic/released audio). iOS: "official audio" + filter.
    final native = defaultTargetPlatform == TargetPlatform.android;
    final f = await _yt.feed(music && !native ? '$query official audio' : query, music: music);
    var all = f.items;
    debugPrint('[Mashify] fetch "$query" music=$music -> ${all.length}: '
        '${all.take(4).map((t) => '${t.cleanTitle} (${t.author})').join(' | ')}');
    if (music) {
      // Music tab: single songs only. Compilations/videos must not slip in via a fallback.
      all = all.where(_isSingleSong).toList();
      if (!native) {
        final strict = all.where(_isAudio).toList();
        if (strict.length >= 4) all = strict;
      }
      return all.take(15).toList();
    }
    final short = all.where((t) => (t.duration?.inMinutes ?? 0) <= 15).toList();
    return (short.length >= 4 ? short : all).take(15).toList();
  }

  Future<void> _loadSection(int i, int gen, bool music) async {
    List<Track>? result;
    final lib = LibraryScope.read(context);
    final data = music ? _dataMusic : _dataAll;
    final failed = music ? _failedMusic : _failedAll;
    final used = music ? _usedMusic : _usedAll;
    final key = _key(i, music);
    final age = lib.homeAge(key);
    if (_forceGen != gen && data[i] != null && age != null && age < _ttl) return; // cache is fresh, no network needed
    for (final q in _sections[i].$2.take(2)) {
      if (_yt.searchBlocked) break;
      try {
        final r = await _fetch(q, music);
        if (r.length >= 3) {
          result = r;
          used[i] = q;
          break;
        }
        debugPrint('[Mashify] section "$key" "$q": only ${r.length} results');
      } catch (e) {
        debugPrint('[Mashify] section "$key" "$q" failed: ${e.toString().split('\n').first}');
      }
    }
    if (!mounted || gen != _gen) return;
    final ok = result;
    if (ok != null) LibraryScope.read(context).saveHome(key, ok);
    // Pre-resolve stream links for the first 2 songs of the top sections so playback starts instantly on tap
    if (ok != null && i < 3 && !_yt.searchBlocked) {
      for (final t in ok.take(2)) {
        _yt.prefetch(t.id);
      }
    }
    setState(() {
      if (ok == null) {
        if (data[i] == null) failed.add(i); // if there is a cache, keep showing it
      } else {
        failed.remove(i);
        data[i] = ok;
      }
    });
  }

  Future<void> _loadFeed(int gen, bool music) async {
    if (_yt.searchBlocked) {
      if (mounted && gen == _feedGen) setState(() => _feedFailed = true);
      return;
    }
    try {
      final f = await _yt.feed(_discoverQuery, music: music);
      if (!mounted || gen != _feedGen) return;
      LibraryScope.read(context)
          .saveHome(music ? '${_discoverKey}MM2' : _discoverKey, f.items.take(20).toList());
      setState(() {
        _feed = f;
        _feedFailed = false;
      });
    } catch (e) {
      debugPrint('[Mashify] discover feed failed: ${e.toString().split('\n').first}');
      if (!mounted || gen != _feedGen) return;
      setState(() => _feedFailed = true);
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

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 5) return 'Late night vibes';
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    if (h < 21) return 'Good evening';
    return 'Good night';
  }

  void _seeAll(int i) {
    // the query that worked last time goes first
    var qs = [if (_usedQuery[i] != null) _usedQuery[i]!, ..._sections[i].$2];
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CategoryScreen(title: _sections[i].$1, queries: qs),
    ));
  }

  void _open(CollectionKind kind) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => CollectionScreen(kind: kind)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = PlayerScope.of(context);
    final lib = LibraryScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final quick = _data[0];
    final rawFeed = _feed?.items ?? _feedCached;
    final feedItems = _music ? rawFeed.where(_isSingleSong).toList() : rawFeed;
    final recents = lib.recents.take(15).toList();

    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: -160,
            left: -80,
            right: -80,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 700),
              height: 420,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  colors: [cs.primary.withValues(alpha: 0.28), Colors.transparent],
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
                // ---------- Top row: avatar + All / Music + shortcuts + search ----------
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 12, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              child: Row(
                                children: [
                                  ClipOval(
                                    child: Image.asset('assets/icon/icon.png', width: 40, height: 40),
                                  ),
                                  const SizedBox(width: 10),
                                  _ModeChip(label: 'All', selected: !_music, onTap: () => _setMode(false)),
                                  const SizedBox(width: 8),
                                  _ModeChip(label: 'Music', selected: _music, onTap: () => _setMode(true)),
                                  const SizedBox(width: 8),
                                  RgbPill(
                                    delay: const Duration(milliseconds: 200),
                                    label: 'Recently played',
                                    onTap: () => _open(CollectionKind.recents),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              widget.onSearchTap();
                            },
                            child: const GlassLite(
                              radius: 22,
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(child: Icon(Icons.search_rounded, size: 24)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // ---------- Quick picks (2 column grid) ----------
                if (quick != null && quick.length >= 4)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        mainAxisExtent: 64,
                      ),
                      itemCount: quick.length >= 6 ? 6 : 4,
                      itemBuilder: (context, i) => _QuickPick(
                        track: quick[i],
                        isCurrent: c.current?.id == quick[i].id,
                        onTap: () => c.playFrom(quick, i),
                      ),
                    ),
                  ),

                // ---------- Recently played ----------
                if (recents.isNotEmpty)
                  SliverToBoxAdapter(
                    child: SectionRow(
                      title: 'Recently played',
                      videos: recents,
                      onPlay: (idx) => c.playFrom(recents, idx),
                      onSeeAll: () => _open(CollectionKind.recents),
                    ),
                  ),

                // ---------- Carousels ----------
                for (var i = 0; i < _sections.length; i++)
                  if (!_failed.contains(i)) // if loading fails, hide the section
                    SliverToBoxAdapter(
                      child: _OnFirstBuild(
                        key: ValueKey('sec$_gen-$_music-$i'),
                        onFirst: () => _ensure(i),
                        child: SectionRow(
                          title: _sections[i].$1,
                          videos: _data[i],
                          onPlay: (idx) => c.playFrom(_data[i]!, idx),
                          onSeeAll: _data[i] == null ? null : () => _seeAll(i),
                        ),
                      ),
                    ),

                // ---------- Infinite "Discover more" ----------
                SliverToBoxAdapter(
                  child: _OnFirstBuild(
                    key: ValueKey('feed$_feedGen'),
                    onFirst: _ensureFeed,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
                      child: Text('Discover more',
                          style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                    ),
                  ),
                ),
                if (feedItems.isEmpty && !_feedFailed)
                  SliverList.builder(itemCount: 5, itemBuilder: (_, __) => const SkeletonTile())
                else
                  SliverList.builder(
                    itemCount: feedItems.length,
                    itemBuilder: (context, i) => TrackTile(
                      track: feedItems[i],
                      isCurrent: c.current?.id == feedItems[i].id,
                      onTap: () => c.playFrom(feedItems, i),
                    ),
                  ),
                if (_feedFailed)
                  SliverToBoxAdapter(
                    child: Center(
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _feedFailed = false);
                          _loadFeed(_feedGen, _music);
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
                if (c.error != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(c.error!, style: TextStyle(color: cs.error)),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Spotify-style compact "quick pick" card.
class _QuickPick extends StatelessWidget {
  const _QuickPick({required this.track, required this.onTap, required this.isCurrent});

  final Track track;
  final VoidCallback onTap;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      scale: 0.97,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: GlassLite(
        radius: 12,
        tint: isCurrent ? const Color(0xFF1ED760).withValues(alpha: 0.25) : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Row(
            children: [
              Artwork(url: track.thumb, size: 64, radius: 0),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  track.cleanTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isCurrent ? const Color(0xFF1ED760) : Colors.white),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Runs a callback once, the first time the screen is built (lazy load).
class _OnFirstBuild extends StatefulWidget {
  const _OnFirstBuild({super.key, required this.onFirst, required this.child});

  final VoidCallback onFirst;
  final Widget child;

  @override
  State<_OnFirstBuild> createState() => _OnFirstBuildState();
}

class _OnFirstBuildState extends State<_OnFirstBuild> {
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


/// "All" / "Music" filter chip (Spotify style: selected = white fill, black text).
class _ModeChip extends StatefulWidget {
  const _ModeChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ModeChip> createState() => _ModeChipState();
}

class _ModeChipState extends State<_ModeChip> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.94 : 1,
        duration: Duration(milliseconds: _down ? 100 : 300),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        // real liquid glass pill; a light green tint when selected
        child: GlassLite(
          radius: 19,
          tint: sel ? const Color(0xFF1ED760).withValues(alpha: 0.55) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 9.5),
            child: Text(
              widget.label,
              style: TextStyle(
                color: Colors.white,
                fontWeight: sel ? FontWeight.w800 : FontWeight.w700,
                fontSize: 14.5,
                height: 1.15,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../widgets/glass.dart';
import '../widgets/rgb_pill.dart';
import 'package:flutter/services.dart';

import '../models/track.dart';
import '../services/library_controller.dart';
import '../services/abr.dart';
import '../services/audio_cache.dart';
import '../services/for_you.dart';
import '../services/home_store.dart';
import '../services/player_controller.dart';
import '../services/power_policy.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/section_row.dart';
import '../widgets/track_tile.dart';
import 'category_screen.dart';
import 'collection_screen.dart';
import 'music_screen.dart';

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
  // The Music tab lives in MusicScreen and shares nothing with this tab.
  bool _musicTab = false;
  final Map<int, List<Track>> _data = {};
  final Set<int> _failed = {};
  final Map<int, String> _usedQuery = {};
  final Set<int> _requested = {}; // which sections have started loading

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
      final c = cache[_key(i)];
      if (c != null && c.isNotEmpty) _data[i] = c;
    }
    _feedCached = cache[_feedKey] ?? const [];
    // Load every Home section right away (not only the visible ones), like Spotify / YouTube Music
    unawaited(NetSpeed.load()); // last session's speed estimate, so quality is right from the first song
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await PowerPolicy.refresh();
      if (!mounted) return;
      // Battery Saver / low battery: only the first sections now, the rest as they scroll into view
      final n = PowerPolicy.bulkOk ? _sections.length : 3;
      for (var i = 0; i < n; i++) {
        _ensure(i);
      }
    });
    // Old saved songs above the size limit (and half-finished downloads) are cleaned up a bit later
    Future<void>.delayed(const Duration(seconds: 30), AudioCache.trim);
    // Warm up the whole Music tab in the background so it opens instantly
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) MusicPreload.start(PlayerScope.read(context).yt, LibraryScope.read(context));
    });
    // Personalized rows (from what you play and like), a bit later so the main sections come first
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (mounted) ForYou.I.refresh(PlayerScope.read(context).yt, LibraryScope.read(context));
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Sections load lazily when they scroll into view, so Home opens fast.
  void _ensure(int i) {
    if (_requested.add(i)) _loadSection(i, _gen);
  }

  void _ensureFeed() {
    if (_feedRequested) return;
    _feedRequested = true;
    _loadFeed(_feedGen);
  }

  String _key(int i) => _sections[i].$1;
  String get _feedKey => _discoverKey;

  /// All <-> Music
  void _setMode(bool music) {
    if (_musicTab == music) return;
    HapticFeedback.selectionClick();
    setState(() => _musicTab = music);
  }

  /// Pull to refresh
  Future<void> _refresh() async {
    _gen++;
    _forceGen = _gen;
    _feedGen++;
    ForYou.I.refresh(_yt, LibraryScope.read(context), force: true);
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

  Future<void> _loadSection(int i, int gen) async {
    final lib = LibraryScope.read(context);
    final yt = _yt;
    final data = _data;
    final failed = _failed;
    final used = _usedQuery;
    final key = _key(i);
    final age = lib.homeAge(key);
    if (_forceGen != gen && data[i] != null && age != null && age < _ttl) return; // cache is fresh, no network needed
    // The store joins a request already running for this section and saves the result itself
    final r = await HomeStore.I.section(key, _sections[i].$2, yt, lib, force: _forceGen == gen);
    if (!mounted || gen != _gen) return;
    final ok = r?.tracks;
    if (r != null && r.query.isNotEmpty) used[i] = r.query;
    // Pre-resolve stream links for the first 2 songs of the top sections so playback starts instantly on tap
    if (ok != null && !_yt.searchBlocked) {
      _yt.prefetchLater(ok.take(3).map((t) => t.id));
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

  Future<void> _loadFeed(int gen) async {
    if (_yt.searchBlocked) {
      if (mounted && gen == _feedGen) setState(() => _feedFailed = true);
      return;
    }
    try {
      final f = await _yt.feed(_discoverQuery);
      if (!mounted || gen != _feedGen) return;
      LibraryScope.read(context)
          .saveHome(_discoverKey, f.items.take(20).toList());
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
    final feedItems = rawFeed;
    final recents = lib.recents.take(15).toList();

    final topRow = RepaintBoundary(child: Padding(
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
                                  _ModeChip(label: 'All', selected: !_musicTab, onTap: () => _setMode(false)),
                                  const SizedBox(width: 8),
                                  _ModeChip(label: 'Music', selected: _musicTab, onTap: () => _setMode(true)),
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
                    ));

    return Scaffold(
      body: _musicTab
          ? MusicScreen(header: SafeArea(bottom: false, child: topRow))
          : Stack(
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
                    child: topRow,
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
                    child: RepaintBoundary(child: SectionRow(
                      title: 'Recently played',
                      videos: recents,
                      onPlay: (idx) => c.playFrom(recents, idx),
                      onSeeAll: () => _open(CollectionKind.recents),
                    )),
                  ),

                // ---------- Made for you ----------
                SliverToBoxAdapter(
                  child: ListenableBuilder(
                    listenable: ForYou.I,
                    builder: (context, _) {
                      final again = lib.listenAgain();
                      Widget row(String title, List<Track> list) => RepaintBoundary(
                            child: SectionRow(
                              title: title,
                              videos: list,
                              onPlay: (idx) => c.playFrom(list, idx),
                            ),
                          );
                      return Column(children: [
                        if (again.length >= 4) row('Listen again', again),
                        for (final s in ForYou.I.sections) row(s.title, s.tracks),
                      ]);
                    },
                  ),
                ),

                // ---------- Carousels ----------
                for (var i = 0; i < _sections.length; i++)
                    if (!_failed.contains(i)) // if loading fails, hide the section
                    SliverToBoxAdapter(
                      child: _OnFirstBuild(
                        key: ValueKey('sec$_gen-$i'),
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
                          _loadFeed(_feedGen);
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

  // Own layer per section: scrolling moves the cached layer instead of re-painting everything.
  @override
  Widget build(BuildContext context) => RepaintBoundary(child: widget.child);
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

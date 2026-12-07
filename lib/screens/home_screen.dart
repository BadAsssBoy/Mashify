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
  /// (title, [search query gulo]) — prothom ta fail korle porer ta try hoy.
  /// Sob fail korle section ta nijei lukiye jay.
  static const _sections = <(String, List<String>)>[
    ('Trending now', ['bangla top songs', 'new bangla songs', 'bangla gaan']),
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
  final Map<int, List<Track>> _data = {};
  final Set<int> _failed = {};
  final Map<int, String> _usedQuery = {};
  final Set<int> _requested = {}; // kon section load shuru hoyeche
  bool _feedRequested = false;
  List<Track> _feedCached = const [];

  SearchFeed? _feed;
  bool _feedLoading = false;
  bool _feedFailed = false;
  int _gen = 0; // refresh korle purono result bad dite
  int _forceGen = -1; // pull-to-refresh hole cache TTL ignore
  static const _ttl = Duration(hours: 8);

  @override
  bool get wantKeepAlive => true;

  YtService get _yt => PlayerScope.read(context).yt;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Ager bar er gaan gulo sathe sathe dekhai — background e notun load hoy
    final cache = LibraryScope.read(context).homeCache;
    for (var i = 0; i < _sections.length; i++) {
      final c = cache[_sections[i].$1];
      if (c != null && c.isNotEmpty) _data[i] = c;
    }
    _feedCached = cache[_discoverKey] ?? const [];
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Section gulo screen e ashle tabei load hoy (lazy), tai home druto khole.
  void _ensure(int i) {
    if (_requested.add(i)) _loadSection(i, _gen);
  }

  void _ensureFeed() {
    if (_feedRequested) return;
    _feedRequested = true;
    _loadFeed(_gen);
  }

  /// Pull to refresh
  Future<void> _refresh() async {
    _gen++;
    _forceGen = _gen;
    setState(() {
      _requested.clear();
      _feedRequested = false;
      _failed.clear();
      _feed = null;
      _feedFailed = false;
    });
    // section gulo notun key paye nijei abar load hobe
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  /// Gaan-er moto choto video gulo agey (mix/live bad), kom hole sob dekhai.
  Future<List<Track>> _fetch(String query) async {
    final f = await _yt.feed(query);
    final all = f.items;
    final short = all.where((t) => (t.duration?.inMinutes ?? 0) <= 15).toList();
    return (short.length >= 4 ? short : all).take(15).toList();
  }

  Future<void> _loadSection(int i, int gen) async {
    List<Track>? result;
    final lib = LibraryScope.read(context);
    final age = lib.homeAge(_sections[i].$1);
    if (_forceGen != gen && _data[i] != null && age != null && age < _ttl) return; // cache fresh, network lagbe na
    for (final q in _sections[i].$2.take(2)) {
      if (_yt.searchBlocked) break;
      try {
        final r = await _fetch(q);
        if (r.length >= 3) {
          result = r;
          _usedQuery[i] = q;
          break;
        }
        debugPrint('[Mashify] section "${_sections[i].$1}" "$q": only ${r.length} results');
      } catch (e) {
        debugPrint('[Mashify] section "${_sections[i].$1}" "$q" failed: ${e.toString().split('\n').first}');
      }
    }
    if (!mounted || gen != _gen) return;
    final ok = result;
    if (ok != null) LibraryScope.read(context).saveHome(_sections[i].$1, ok);
    setState(() {
      if (ok == null) {
        if (_data[i] == null) _failed.add(i); // cache thakle dekhai thakbe
      } else {
        _failed.remove(i);
        _data[i] = ok;
      }
    });
  }

  Future<void> _loadFeed(int gen) async {
    if (_yt.searchBlocked) {
      if (mounted && gen == _gen) setState(() => _feedFailed = true);
      return;
    }
    try {
      final f = await _yt.feed(_discoverQuery);
      if (!mounted || gen != _gen) return;
      LibraryScope.read(context).saveHome(_discoverKey, f.items.take(20).toList());
      setState(() {
        _feed = f;
        _feedFailed = false;
      });
    } catch (e) {
      debugPrint('[Mashify] discover feed failed: ${e.toString().split('\n').first}');
      if (!mounted || gen != _gen) return;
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
    // jei query ta kaj korechilo seta age
    final qs = [if (_usedQuery[i] != null) _usedQuery[i]!, ..._sections[i].$2];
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
    final feedItems = _feed?.items ?? _feedCached;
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
                // ---------- Header ----------
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset('assets/icon/icon.png', width: 48, height: 48),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_greeting.toUpperCase(),
                                    style: tt.labelMedium
                                        ?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.6)),
                                const SizedBox(height: 4),
                                Text('Mashify', style: tt.displaySmall),
                              ],
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              widget.onSearchTap();
                            },
                            child: const GlassPanel(
                              radius: 26,
                              child: SizedBox(
                                width: 52,
                                height: 52,
                                child: Center(child: Icon(Icons.search_rounded, size: 26)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // ---------- Shortcuts ----------
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        RgbPill(
                          label: 'Liked Songs',
                          onTap: () => _open(CollectionKind.liked),
                        ),
                        RgbPill(
                          label: 'Recently played',
                          onTap: () => _open(CollectionKind.recents),
                        ),
                      ],
                    ),
                  ),
                ),

                // ---------- Quick picks (2 column grid) ----------
                if (quick != null && quick.length >= 6)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        mainAxisExtent: 58,
                      ),
                      itemCount: 6,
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
                  if (!_failed.contains(i)) // load na hole section lukiye jay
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
                    key: ValueKey('feed$_gen'),
                    onFirst: _ensureFeed,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
                      child: Text('Discover more', style: tt.titleLarge),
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

/// Spotify er moto compact "quick pick" card.
class _QuickPick extends StatelessWidget {
  const _QuickPick({required this.track, required this.onTap, required this.isCurrent});

  final Track track;
  final VoidCallback onTap;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.97,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              (isCurrent ? cs.primary : Colors.white).withValues(alpha: isCurrent ? 0.30 : 0.16),
              (isCurrent ? cs.primary : Colors.white).withValues(alpha: isCurrent ? 0.12 : 0.05),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: Row(
            children: [
              Artwork(url: track.thumb, size: 58, radius: 0),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  track.cleanTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700, color: isCurrent ? cs.primary : null),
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

/// Prothombar screen e build hole ekbar callback chalay (lazy load).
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

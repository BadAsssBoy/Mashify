import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/music_filter.dart';
import '../core/utils.dart';
import '../models/track.dart';
import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../services/power_policy.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_menu.dart';

const _kGreen = Color(0xFF1ED760);

/// Same song under different ids (Topic upload vs lyric video) gets the same key.
String _songKey(Track t) => '${MusicFilter.norm(t.cleanTitle)}|${MusicFilter.norm(t.cleanArtist)}';

List<Track> _uniq(List<Track> l) {
  final seen = <String>{};
  return [for (final t in l) if (seen.add(_songKey(t))) t];
}

/// Starts the warm-up of the whole Music tab once per app launch.
class MusicPreload {
  static void start(YtService yt, LibraryController lib) => MusicStore.I.loadAll(yt, lib);
}

/// App-level data layer for the Music tab (Spotify / YouTube Music style): loading lives here, not in
/// the screen, so it keeps going when the tab is closed, never runs twice for the same section,
/// and the screen only reads the cache and listens for changes.
class MusicStore extends ChangeNotifier {
  MusicStore._();
  static final MusicStore I = MusicStore._();

  final Map<int, Future<List<Track>?>> _inflight = {};

  /// Song key -> section index, for the mixed sections, so one song shows in only one of them.
  final Map<String, int> _claimed = {};
  bool _claimsReady = false;
  Future<void>? _all;

  void _initClaims(LibraryController lib) {
    if (_claimsReady) return;
    _claimsReady = true;
    for (var i = 1; i < _MusicScreenState._sections.length; i++) {
      if (!_MusicScreenState._mixedTitles.contains(_MusicScreenState._sections[i].$1)) continue;
      final c = lib.homeCache[_MusicScreenState._key(i)];
      if (c != null) {
        for (final t in c) {
          _claimed[_songKey(t)] = i;
        }
      }
    }
  }

  /// Loads every section in the background, 3 at a time: the top ones first (so the tab is ready
  /// when it is opened), the rest right after. Fresh cache entries are skipped.
  Future<void> loadAll(YtService yt, LibraryController lib) {
    return _all ??= () async {
      // Battery Saver or low battery: only the first screen is loaded ahead, the rest when scrolled to
      await PowerPolicy.refresh();
      final n = PowerPolicy.bulkOk ? _MusicScreenState._sections.length : 4;
      var next = 0;
      Future<void> worker() async {
        while (next < n) {
          final i = next++;
          try {
            await load(i, yt, lib);
          } catch (_) {/* one failed section must not stop the others */}
        }
      }

      await Future.wait([for (var w = 0; w < 3; w++) worker()]);
      debugPrint('[Mashify] music preload done ($n sections)');
    }();
  }

  /// Loads one section, or joins the load that is already running. Returns the songs, or null.
  Future<List<Track>?> load(int i, YtService yt, LibraryController lib, {bool force = false}) {
    _initClaims(lib);
    final key = _MusicScreenState._key(i);
    final have = lib.homeCache[key];
    final age = lib.homeAge(key);
    final ttl = i == 0 ? _MusicScreenState._newTtl : _MusicScreenState._ttl;
    if (!force && have != null && have.isNotEmpty && age != null && age < ttl) return Future.value(have);
    return _inflight[i] ??= _run(i, yt, lib).whenComplete(() => _inflight.remove(i));
  }

  Future<List<Track>?> _run(int i, YtService yt, LibraryController lib) async {
    final key = _MusicScreenState._key(i);
    final title = _MusicScreenState._sections[i].$1;
    List<Track>? out;
    if (i == 0) {
      out = await _runNew(yt, lib, key);
    } else {
      for (final q in _MusicScreenState._sections[i].$2.take(2)) {
        if (yt.searchBlocked) break;
        try {
          // the first sections are on screen at launch: skip the background search queue
          final f = await MusicFilter.search(yt, q, priority: i <= 3);
          final songs = _MusicScreenState._filterFor(i, MusicFilter.clean(f.items), _claimed);
          debugPrint('[Mashify] music "$q" -> ${f.items.length} raw, ${songs.length} songs: '
              '${f.items.take(3).map((t) => '${t.cleanTitle} (${t.author})').join(' | ')}');
          if (songs.length >= 3) {
            out = songs.take(15).toList();
            break;
          }
        } catch (e) {
          debugPrint('[Mashify] music "$q" failed: ${e.toString().split('\n').first}');
        }
      }
    }
    if (out != null) {
      if (_MusicScreenState._mixedTitles.contains(title) && i != 0) {
        for (final t in out) {
          _claimed[_songKey(t)] = i;
        }
      }
      lib.saveHome(key, out);
      if (!yt.searchBlocked) {
        // start resolving so playback begins right away (the featured section gets more)
        yt.prefetchLater(out.take(i == 0 ? 6 : 3).map((t) => t.id));
      }
      notifyListeners();
      return out;
    }
    final old = lib.homeCache[key];
    return (old != null && old.isNotEmpty) ? old : null;
  }

  /// New releases: runs every query at once, saves the list as soon as the first one answers,
  /// then re-merges (interleaved) as the others arrive so all languages end up at the top.
  Future<List<Track>?> _runNew(YtService yt, LibraryController lib, String key) async {
    if (yt.searchBlocked) return null;
    final qs = _MusicScreenState._newQueries;
    final lists = List<List<Track>>.filled(qs.length, const <Track>[]);
    await Future.wait([
      for (var k = 0; k < qs.length; k++)
        () async {
          try {
            final f = await MusicFilter.search(yt, qs[k], priority: true);
            lists[k] = MusicFilter.clean(f.items);
          } catch (e) {
            debugPrint('[Mashify] music new "${qs[k]}" failed: ${e.toString().split('\n').first}');
          }
          final part = _interleave(lists);
          if (part.length >= 3) {
            lib.saveHome(key, part.take(24).toList());
            notifyListeners();
          }
        }(),
    ]);
    final merged = _interleave(lists);
    debugPrint('[Mashify] music new releases -> ${merged.length} songs');
    return merged.length >= 3 ? merged.take(24).toList() : null;
  }
}

/// Round-robin merge of several lists, dropping repeated songs.
List<Track> _interleave(List<List<Track>> lists) {
  final seen = <String>{};
  final out = <Track>[];
  final longest = lists.fold<int>(0, (m, l) => l.length > m ? l.length : m);
  for (var n = 0; n < longest; n++) {
    for (final l in lists) {
      if (n < l.length && seen.add(_songKey(l[n]))) out.add(l[n]);
    }
  }
  return out;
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
  /// (title, [queries]). Index 0 is "New releases" (merged from several queries, feeds the hero).
  static const _sections = <(String, List<String>)>[
    ('New releases', _newQueries),
    ('Top songs', ['bangla hit songs', 'top bangla songs']),
    ('Tahsan', ['tahsan', 'tahsan khan']),
    ('Habib Wahid', ['habib wahid']),
    ('Coke Studio Bangla', ['coke studio bangla']),
    ('Arnob', ['arnob', 'arnob songs']),
    ('Minar Rahman', ['minar rahman']),
    ('Imran Mahmudul', ['imran mahmudul']),
    ('Pritom Hasan', ['pritom hasan']),
    ('Shironamhin', ['shironamhin']),
    ('Ayub Bachchu', ['ayub bachchu']),
    ('Arijit Singh', ['arijit singh songs']),
    ('Atif Aslam', ['atif aslam songs']),
    ('Shreya Ghoshal', ['shreya ghoshal']),
    ('Jubin Nautiyal', ['jubin nautiyal']),
    ('Kishore Kumar', ['kishore kumar']),
    ('Anuv Jain', ['anuv jain']),
    ('Ed Sheeran', ['ed sheeran']),
    ('Taylor Swift', ['taylor swift']),
    ('The Weeknd', ['the weeknd']),
    ('Eminem', ['eminem']),
  ];
  static const _newQueries = [
    'new bangla songs 2026',
    'new hindi songs 2026',
    'new english songs 2026',
  ];
  /// Sections that are one artist's songs (New releases, Top songs and Coke Studio Bangla are mixed).
  static const _mixedTitles = {'New releases', 'Top songs', 'Coke Studio Bangla'};

  /// Every single-artist section title; mixed sections (except New releases) never contain these artists.
  static final _artistNames = [for (final s in _sections) if (!_mixedTitles.contains(s.$1)) s.$1];

  /// Applies a section's rules: original releases only, the right artist, no repeats, no overlap.
  static List<Track> _filterFor(int i, List<Track> songs, Map<String, int> claimed) {
    final title = _sections[i].$1;
    var out = _uniq(songs);
    if (!_mixedTitles.contains(title)) {
      out = out.where((t) => MusicFilter.artistMatches(t, title)).toList();
    } else if (i != 0) {
      out = out
          .where((t) =>
              !_artistNames.any((a) => MusicFilter.artistMatches(t, a)) &&
              (claimed[_songKey(t)] ?? i) == i)
          .toList();
    }
    return out;
  }

  static const _feedQuery = 'new songs';
  static const _ttl = Duration(hours: 8);
  /// New releases go stale faster than artist catalogs.
  static const _newTtl = Duration(hours: 2);

  static String _key(int i) => 'music5:${_sections[i].$1}';
  static const _feedKey = 'music5:__feed';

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
    MusicStore.I.addListener(_syncFromStore);
  }

  /// The store saved new lists: show them.
  void _syncFromStore() {
    if (!mounted) return;
    final cache = LibraryScope.read(context).homeCache;
    var changed = false;
    for (var i = 0; i < _sections.length; i++) {
      final c = cache[_key(i)];
      if (c != null && c.isNotEmpty && !identical(_data[i], c)) {
        _data[i] = c;
        _failed.remove(i);
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  @override
  void dispose() {
    MusicStore.I.removeListener(_syncFromStore);
    _scroll.dispose();
    super.dispose();
  }

  List<Track> _feedClean = const [];
  int _feedCleanFor = -1;
  SearchFeed? _feedCleanSrc;

  /// Filtering runs regexes over every item, so only redo it when the feed actually changed.
  List<Track> _cleanFeed() {
    final f = _feed;
    if (f == null) return _feedCached;
    if (!identical(f, _feedCleanSrc) || f.items.length != _feedCleanFor) {
      _feedCleanSrc = f;
      _feedCleanFor = f.items.length;
      _feedClean = MusicFilter.clean(f.items);
    }
    return _feedClean;
  }

  void _ensure(int i) {
    if (_requested.add(i)) _load(i, _gen);
  }

  Future<void> _load(int i, int gen) async {
    final lib = LibraryScope.read(context);
    final res = await MusicStore.I.load(i, _yt, lib, force: _forceGen == gen);
    if (!mounted || gen != _gen) return;
    if (res != null) {
      // download the first covers now so they are already there when the cards draw
      for (final t in res.take(i == 0 ? 6 : 4)) {
        precacheImage(CachedNetworkImageProvider(t.thumb), context, onError: (_, __) {});
      }
    }
    setState(() {
      if (res == null) {
        if (_data[i] == null) _failed.add(i);
      } else {
        _failed.remove(i);
        _data[i] = res;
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
      builder: (_) => MusicCategoryScreen(
        title: _sections[i].$1,
        queries: _sections[i].$2,
        merge: i == 0,
        artist: _mixedTitles.contains(_sections[i].$1) ? null : _sections[i].$1,
        excludeArtists: (_mixedTitles.contains(_sections[i].$1) && i != 0) ? _artistNames : const [],
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final tt = Theme.of(context).textTheme;
    final rawFeed = _cleanFeed();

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
              SliverToBoxAdapter(child: RepaintBoundary(child: widget.header)),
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
    if (_failed.contains(0)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 60, 20, 20),
        child: Center(
          child: TextButton.icon(
            onPressed: () {
              setState(() {
                _failed.remove(0);
                _requested.remove(0);
              });
              _ensure(0);
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Couldn\'t load. Tap to retry'),
          ),
        ),
      );
    }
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
          title: 'New releases',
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
  const MusicCategoryScreen({
    super.key,
    required this.title,
    required this.queries,
    this.merge = false,
    this.artist,
    this.excludeArtists = const [],
  });

  final String title;
  final List<String> queries;

  /// true: load every query and interleave them (New releases); false: use the first query that works.
  final bool merge;

  /// Keep only this artist's songs (artist sections).
  final String? artist;

  /// Drop songs by these artists (mixed sections).
  final List<String> excludeArtists;

  @override
  State<MusicCategoryScreen> createState() => _MusicCategoryScreenState();
}

class _MusicCategoryScreenState extends State<MusicCategoryScreen> {
  final _scroll = ScrollController();
  List<SearchFeed> _feeds = const [];
  bool _loading = true, _loadingMore = false, _failed = false;

  bool get _exhausted => _feeds.every((f) => f.exhausted);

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

  /// Original releases only, by the right artist, without repeats.
  List<Track> _rules(List<Track> l) {
    var out = _uniq(MusicFilter.clean(l));
    final a = widget.artist;
    if (a != null) out = out.where((t) => MusicFilter.artistMatches(t, a)).toList();
    if (widget.excludeArtists.isNotEmpty) {
      out = out.where((t) => !widget.excludeArtists.any((x) => MusicFilter.artistMatches(t, x))).toList();
    }
    return out;
  }

  List<Track> _songsCache = const [];
  int _songsKey = -1;

  List<Track> get _songs {
    final key = _feeds.fold<int>(_feeds.length, (a, f) => a * 31 + f.items.length);
    if (key != _songsKey) {
      _songsKey = key;
      _songsCache = widget.merge
          ? _interleave([for (final f in _feeds) _rules(f.items)])
          : (_feeds.isEmpty ? const [] : _rules(_feeds.first.items));
    }
    return _songsCache;
  }

  Future<void> _load() async {
    final yt = PlayerScope.read(context).yt;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final feeds = <SearchFeed>[];
    if (widget.merge) {
      await Future.wait(widget.queries.map((q) async {
        try {
          final f = await MusicFilter.search(yt, q, priority: true);
          if (_rules(f.items).isNotEmpty) feeds.add(f);
        } catch (_) {/* skip this query */}
      }));
    } else {
      for (final q in widget.queries) {
        try {
          final f = await MusicFilter.search(yt, q, priority: true);
          if (_rules(f.items).length >= 3) {
            feeds.add(f);
            break;
          }
        } catch (_) {/* try the next query */}
      }
    }
    if (!mounted) return;
    setState(() {
      _feeds = feeds;
      _songsKey = -1;
      _failed = feeds.isEmpty;
      _loading = false;
    });
    // Filtering removes compilations, so pull more pages until the list is long enough
    for (var n = 0; n < 3 && mounted && _songs.length < 15 && _feeds.isNotEmpty && !_exhausted; n++) {
      await _more();
    }
  }

  Future<void> _more() async {
    if (_feeds.isEmpty || _loadingMore || _exhausted) return;
    setState(() => _loadingMore = true);
    await Future.wait([for (final f in _feeds) if (!f.exhausted) f.more()]);
    if (mounted) setState(() => _loadingMore = false);
  }

  /// For autoplay: loads the next page and returns all single songs so far.
  Future<List<Track>> _moreSongs() async {
    if (_feeds.isEmpty || _exhausted) return const [];
    await Future.wait([for (final f in _feeds) if (!f.exhausted) f.more()]);
    return _songs;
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
                        c.playFrom(items, 0, loadMore: _moreSongs);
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
                onTap: () => c.playFrom(items, i, loadMore: _moreSongs),
              ),
            ),
          if (_loadingMore || (_feeds.isNotEmpty && !_exhausted && !_loading))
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

  // Each section gets its own layer: scrolling then only moves the cached layer
  // instead of re-painting every row, cover and shadow on every frame.
  @override
  Widget build(BuildContext context) => RepaintBoundary(child: widget.child);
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
                // Decoding at 24px and stretching it gives a soft blur for free (a real blur filter
                // is re-run by the GPU on every scroll frame).
                CachedNetworkImage(
                  imageUrl: track.thumb,
                  fit: BoxFit.cover,
                  memCacheWidth: 24,
                  filterQuality: FilterQuality.medium,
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
                            Text('NEW RELEASE',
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
                    // on screen (or about to be): resolve its stream link in the background
                    PlayerScope.read(context).yt.prefetchLater([t.id]);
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

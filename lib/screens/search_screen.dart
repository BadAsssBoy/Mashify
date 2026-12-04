import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/library_controller.dart';
import '../services/player_controller.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/track_tile.dart';

/// Live search: type korar sathe sathe result ashe, niche scroll korle aro load hoy.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> with AutomaticKeepAliveClientMixin {
  static const _browse = <(String, String, Color)>[
    ('Trending', 'bangla top songs', Color(0xFFE8115B)),
    ('Lo-fi', 'lofi chill beats', Color(0xFF5038A0)),
    ('Bollywood', 'bollywood hits', Color(0xFFDC148C)),
    ('Coke Studio', 'coke studio bangla', Color(0xFFBA5D07)),
    ('Acoustic', 'acoustic chill songs', Color(0xFF0D7377)),
    ('Workout', 'workout music', Color(0xFF8D67AB)),
    ('Old is gold', 'old bangla songs hits', Color(0xFF477D95)),
    ('Hip-hop', 'hip hop top songs', Color(0xFFBC5900)),
    ('Pop', 'pop hits', Color(0xFF1E3264)),
    ('Party', 'party songs', Color(0xFFE13300)),
  ];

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
      _loading = true;
      _error = null;
    });
    // suggestions alada, result er jonno opekkha kore na
    unawaited(_yt.suggestions(q).then((s) {
      if (mounted && gen == _gen) setState(() => _suggestions = s.where((e) => e != q).toList());
    }));
    try {
      final f = await _yt.feed(q, priority: true);
      if (!mounted || gen != _gen) return;
      setState(() => _feed = f);
      if (_scroll.hasClients) _scroll.jumpTo(0);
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = PlayerScope.of(context);
    final lib = LibraryScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = _feed?.items ?? const [];
    final hasQuery = _ctrl.text.trim().isNotEmpty;

    Widget body;
    if (!hasQuery) {
      final hist = lib.searches.take(8).toList();
      body = CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (hist.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                child: Row(
                  children: [
                    Expanded(child: Text('Recent searches', style: tt.titleMedium)),
                    TextButton(onPressed: lib.clearSearches, child: const Text('Clear all')),
                  ],
                ),
              ),
            ),
            SliverList.builder(
              itemCount: hist.length,
              itemBuilder: (context, i) => ListTile(
                dense: true,
                contentPadding: const EdgeInsets.only(left: 20, right: 8),
                leading: Icon(Icons.history_rounded, color: cs.onSurfaceVariant),
                title: Text(hist[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: Icon(Icons.close_rounded, size: 20, color: cs.onSurfaceVariant),
                  onPressed: () => lib.removeSearch(hist[i]),
                ),
                onTap: () => _setQuery(hist[i]),
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Text('Browse all', style: tt.titleMedium),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: 84,
              ),
              itemCount: _browse.length,
              itemBuilder: (context, i) {
                final (label, query, color) = _browse[i];
                return Pressable(
                  scale: 0.97,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _setQuery(query);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color, Color.lerp(color, Colors.black, 0.45)!],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.topLeft,
                    child: Text(label,
                        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: Colors.white)),
                  ),
                );
              },
            ),
          ),
        ],
      );
    } else if (_loading && items.isEmpty) {
      body = ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 8,
        itemBuilder: (_, __) => const SkeletonTile(),
      );
    } else if (_error != null) {
      body = _Message(icon: Icons.wifi_off_rounded, text: _error!);
    } else if (_feed != null && items.isEmpty) {
      body = const _Message(icon: Icons.search_off_rounded, text: 'Nothing found');
    } else {
      final hasSugg = _suggestions.isNotEmpty;
      final offset = hasSugg ? 1 : 0;
      body = ListView.builder(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: items.length + offset + 1,
        itemBuilder: (context, i) {
          if (hasSugg && i == 0) {
            return SizedBox(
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
            );
          }
          final idx = i - offset;
          if (idx == items.length) {
            // list er shesh e loader
            return (_loadingMore || (_feed != null && !_feed!.exhausted))
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                : const SizedBox(height: 24);
          }
          final v = items[idx];
          return TrackTile(
            track: v,
            isCurrent: c.current?.id == v.id,
            onTap: () {
              _focus.unfocus();
              if (_query.isNotEmpty) LibraryScope.read(context).addSearch(_query); // gaan chaple search save
              c.playFrom(items, idx);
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
                child: Text('Search', style: tt.headlineSmall),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Container(
                height: 54,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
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
                          hintText: 'Songs, artists, albums',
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

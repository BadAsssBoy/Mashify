import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/track.dart';
import '../services/player_controller.dart';
import '../services/yt_service.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/track_tile.dart';

/// "See all": every song in a category; scrolling down loads more.
class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key, required this.title, required this.queries});

  final String title;
  final List<String> queries; // the first one runs, otherwise the next

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen> {
  final _scroll = ScrollController();
  SearchFeed? _feed;
  bool _loading = true;
  bool _loadingMore = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final yt = PlayerScope.read(context).yt;
    setState(() {
      _loading = true;
      _failed = false;
    });
    SearchFeed? feed;
    for (final q in widget.queries) {
      try {
        final f = await yt.feed(q, priority: true);
        if (f.items.length >= 3) {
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
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 700) _loadMore();
  }

  Future<void> _loadMore() async {
    final f = _feed;
    if (f == null || _loadingMore || f.exhausted) return;
    setState(() => _loadingMore = true);
    await f.more();
    if (mounted) setState(() => _loadingMore = false);
  }

  /// For autoplay: loads the next page and returns the whole list so far.
  Future<List<Track>> _moreItems() async {
    final f = _feed;
    if (f == null || f.exhausted) return const [];
    await f.more();
    return List.of(f.items);
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = _feed?.items ?? const [];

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
                        c.playFrom(items, 0, loadMore: _moreItems);
                      },
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                        child: Icon(Icons.play_arrow_rounded, size: 34, color: cs.onPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_loading)
            SliverList.builder(itemCount: 10, itemBuilder: (_, __) => const SkeletonTile())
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
              itemBuilder: (context, i) => TrackTile(
                track: items[i],
                isCurrent: c.current?.id == items[i].id,
                onTap: () => c.playFrom(items, i, loadMore: _moreItems),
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

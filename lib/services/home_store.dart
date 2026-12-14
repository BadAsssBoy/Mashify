import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/track.dart';
import 'library_controller.dart';
import 'yt_service.dart';

/// Loads Home sections outside the widgets: one request per section at a time (a second caller joins
/// the first), the result is saved even if the screen was closed meanwhile, and a section that was
/// just loaded is not fetched again for a couple of minutes.
class HomeStore {
  HomeStore._();

  static final HomeStore I = HomeStore._();

  final Map<String, Future<({List<Track> tracks, String query})?>> _inflight = {};
  final Map<String, DateTime> _done = {};

  /// [query] is empty when the saved list was reused without a request.
  Future<({List<Track> tracks, String query})?> section(
    String key,
    List<String> queries,
    YtService yt,
    LibraryController lib, {
    bool force = false,
  }) {
    final running = _inflight[key];
    if (running != null) return running;
    if (!force) {
      final at = _done[key];
      final cached = lib.homeCache[key];
      if (at != null && cached != null && cached.isNotEmpty && DateTime.now().difference(at) < const Duration(minutes: 2)) {
        return Future.value((tracks: cached, query: ''));
      }
    }
    final f = _run(key, queries, yt, lib).whenComplete(() => _inflight.remove(key));
    return _inflight[key] = f;
  }

  /// Song-length videos first (no mixes/live); if too few, show everything.
  static Future<List<Track>> _fetch(YtService yt, String query) async {
    final f = await yt.feed(query);
    final all = f.items;
    debugPrint('[Mashify] fetch "$query" -> ${all.length}');
    final short = all.where((t) => (t.duration?.inMinutes ?? 0) <= 15).toList();
    return (short.length >= 4 ? short : all).take(15).toList();
  }

  Future<({List<Track> tracks, String query})?> _run(
      String key, List<String> queries, YtService yt, LibraryController lib) async {
    // if the first query fails, the next is tried
    for (final q in queries.take(2)) {
      if (yt.searchBlocked) break;
      try {
        final r = await _fetch(yt, q);
        if (r.length >= 3) {
          lib.saveHome(key, r);
          _done[key] = DateTime.now();
          return (tracks: r, query: q);
        }
        debugPrint('[Mashify] section "$key" "$q": only ${r.length} results');
      } catch (e) {
        debugPrint('[Mashify] section "$key" "$q" failed: ${e.toString().split('\n').first}');
      }
    }
    return null;
  }
}

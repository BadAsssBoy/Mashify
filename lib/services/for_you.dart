import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/music_filter.dart';
import '../models/track.dart';
import 'library_controller.dart';
import 'net_state.dart';
import 'power_policy.dart';
import 'yt_service.dart';

class ForYouSection {
  const ForYouSection(this.title, this.tracks);

  final String title;
  final List<Track> tracks;
}

/// Personalized rows on Home ("Daily mix", "More from your top artists"), built from what you play and like.
/// "Listen again" is computed locally by [LibraryController.listenAgain].
class ForYou extends ChangeNotifier {
  ForYou._();

  static final ForYou I = ForYou._();

  static const _ttl = Duration(hours: 12);

  List<ForYouSection> sections = const [];
  bool _busy = false;
  String _sig = '';
  DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);

  static String _key(String artist) => 'foryou:$artist';

  static String _songKey(Track t) => '${MusicFilter.norm(t.cleanTitle)}|${MusicFilter.norm(t.cleanArtist)}';

  Future<void> refresh(YtService yt, LibraryController lib, {bool force = false}) async {
    if (_busy) return;
    final artists = lib.topArtists(n: 3);
    if (artists.isEmpty) {
      if (sections.isNotEmpty) {
        sections = const [];
        notifyListeners();
      }
      return;
    }
    final sig = artists.join('|');
    if (!force && sig == _sig && DateTime.now().difference(_at) < const Duration(hours: 6)) return;
    _busy = true;
    try {
      // 1) what is already saved shows immediately
      final lists = <String, List<Track>>{};
      for (final a in artists) {
        final c = lib.homeCache[_key(a)];
        if (c != null) lists[a] = c;
      }
      _publish(lib, artists, lists);

      // 2) stale or missing artists are loaded one by one (not on Battery Saver / offline)
      if (NetState.online && PowerPolicy.bulkOk) {
        for (final a in artists) {
          final age = lib.homeAge(_key(a));
          if (!force && lists[a] != null && age != null && age < _ttl) continue;
          if (yt.searchBlocked) break;
          try {
            final f = await MusicFilter.search(yt, '$a songs');
            final seen = <String>{};
            final songs = [
              for (final t in MusicFilter.clean(f.items))
                if (MusicFilter.artistMatches(t, a) && seen.add(_songKey(t))) t
            ].take(25).toList();
            debugPrint('[Mashify] for you: "$a" -> ${songs.length} songs');
            if (songs.length >= 3) {
              lib.saveHome(_key(a), songs);
              lists[a] = songs;
              _publish(lib, artists, lists);
            }
          } catch (e) {
            debugPrint('[Mashify] for you: "$a" failed: ${e.toString().split('\n').first}');
          }
        }
      }
      _sig = sig;
      _at = DateTime.now();
    } finally {
      _busy = false;
    }
  }

  /// Same mix all day, a new one tomorrow.
  static int _daySeed() {
    final d = DateTime.now();
    return d.year * 10000 + d.month * 100 + d.day;
  }

  void _publish(LibraryController lib, List<String> artists, Map<String, List<Track>> lists) {
    final recent = lib.recents.take(10).map((t) => t.id).toSet();
    List<Track> fresh(String a) => [for (final t in lists[a] ?? const <Track>[]) if (!recent.contains(t.id)) t];

    final out = <ForYouSection>[];
    // Daily mix: the top artists' songs, taken in turns
    final rnd = math.Random(_daySeed());
    final cols = [for (final a in artists) fresh(a)..shuffle(rnd)];
    final pool = <Track>[];
    final seen = <String>{};
    for (var i = 0; pool.length < 30; i++) {
      var any = false;
      for (final c in cols) {
        if (i < c.length) {
          any = true;
          if (seen.add(_songKey(c[i]))) pool.add(c[i]);
        }
      }
      if (!any) break;
    }
    if (pool.length >= 6) out.add(ForYouSection('Daily mix', pool));
    for (final a in artists.take(2)) {
      final l = fresh(a);
      if (l.length >= 5) out.add(ForYouSection('More from $a', l));
    }
    sections = out;
    notifyListeners();
  }
}

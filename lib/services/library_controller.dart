import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

class Playlist {
  Playlist({required this.id, required this.name, List<Track>? tracks}) : tracks = tracks ?? [];

  final String id;
  String name;
  final List<Track> tracks;

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        tracks: [for (final t in (j['tracks'] as List)) Track.fromJson(Map<String, dynamic>.from(t as Map))],
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'tracks': [for (final t in tracks) t.toJson()]};
}

/// How often a song was played and when last, for personalized mixes.
class PlayStat {
  PlayStat(this.track, this.plays, this.last);

  final Track track;
  int plays;
  int last; // millisecondsSinceEpoch
}

/// Liked songs, playlists and recently played: saved on the phone.
class LibraryController extends ChangeNotifier {
  LibraryController._(this._prefs);

  static const _key = 'mashify_library_v1';
  static const _statsKey = 'mashify_stats_v1';
  static const _homeKey = 'mashify_home_v1';
  static const _homeTsKey = 'mashify_home_ts_v1';
  static const _maxSearches = 20;
  static const _maxRecents = 30;

  final SharedPreferences? _prefs;
  final List<Track> liked = [];
  final List<Track> recents = [];
  final List<Playlist> playlists = [];
  final List<String> searches = [];
  final Map<String, PlayStat> _stats = {};
  List<Track>? _againMemo;

  /// Last song list of the Home sections, so it shows immediately when the app opens.
  final Map<String, List<Track>> homeCache = {};
  final Map<String, int> _homeTs = {};

  /// How old the cache is (null if there is none).
  Duration? homeAge(String key) {
    final t = _homeTs[key];
    if (t == null) return null;
    return DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(t));
  }

  static Future<LibraryController> load() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[Mashify] prefs unavailable: $e');
    }
    final c = LibraryController._(prefs);
    try {
      final raw = prefs?.getString(_key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        c.liked.addAll([for (final t in (j['liked'] as List? ?? [])) Track.fromJson(Map<String, dynamic>.from(t as Map))]);
        c.recents.addAll([for (final t in (j['recents'] as List? ?? [])) Track.fromJson(Map<String, dynamic>.from(t as Map))]);
        c.playlists.addAll([for (final p in (j['playlists'] as List? ?? [])) Playlist.fromJson(Map<String, dynamic>.from(p as Map))]);
        c.searches.addAll([for (final q in (j['searches'] as List? ?? [])) q.toString()]);
      }
    } catch (e) {
      debugPrint('[Mashify] library parse failed: $e');
    }
    try {
      final raw = prefs?.getString(_statsKey);
      if (raw != null) {
        for (final e in (jsonDecode(raw) as List)) {
          final m = Map<String, dynamic>.from(e as Map);
          final t = Track.fromJson(Map<String, dynamic>.from(m['t'] as Map));
          c._stats[t.id] = PlayStat(t, (m['n'] as num).toInt(), (m['l'] as num).toInt());
        }
      }
      if (c._stats.isEmpty && c.recents.isNotEmpty) {
        // first run with this feature: start from what was played before
        final now = DateTime.now().millisecondsSinceEpoch;
        for (var i = 0; i < c.recents.length; i++) {
          c._stats[c.recents[i].id] = PlayStat(c.recents[i], 1, now - i * 3600000);
        }
      }
    } catch (e) {
      debugPrint('[Mashify] stats parse failed: $e');
    }
    try {
      final raw = prefs?.getString(_homeKey);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        j.forEach((k, v) {
          c.homeCache[k] = [for (final t in (v as List)) Track.fromJson(Map<String, dynamic>.from(t as Map))];
        });
      }
    } catch (e) {
      debugPrint('[Mashify] home cache parse failed: $e');
    }
    try {
      final raw = prefs?.getString(_homeTsKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) => c._homeTs[k] = (v as num).toInt());
      }
    } catch (_) {}
    return c;
  }

  void _save() {
    notifyListeners();
    try {
      _prefs?.setString(
        _key,
        jsonEncode({
          'liked': [for (final t in liked) t.toJson()],
          'recents': [for (final t in recents) t.toJson()],
          'playlists': [for (final p in playlists) p.toJson()],
          'searches': searches,
        }),
      );
    } catch (e) {
      debugPrint('[Mashify] library save failed: $e');
    }
  }

  // ---------- Liked ----------
  bool isLiked(String id) => liked.any((t) => t.id == id);

  /// Returns the new state (true = now liked)
  bool toggleLike(Track t) {
    final i = liked.indexWhere((x) => x.id == t.id);
    final nowLiked = i < 0;
    if (nowLiked) {
      liked.insert(0, t);
    } else {
      liked.removeAt(i);
    }
    _save();
    return nowLiked;
  }

  // ---------- Search history ----------
  void addSearch(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    searches.removeWhere((x) => x.toLowerCase() == q.toLowerCase());
    searches.insert(0, q);
    if (searches.length > _maxSearches) searches.removeRange(_maxSearches, searches.length);
    _save();
  }

  void removeSearch(String q) {
    searches.remove(q);
    _save();
  }

  void clearSearches() {
    searches.clear();
    _save();
  }

  /// Forgets what was played: Recently played and the taste behind "Made for you".
  void clearListening() {
    recents.clear();
    _stats.clear();
    _againMemo = null;
    try {
      _prefs?.remove(_statsKey);
    } catch (_) {}
    _save();
  }

  /// Clears the Home cache; Home loads fresh the next time it opens.
  void clearHomeCache() {
    homeCache.clear();
    _homeTs.clear();
    _prefs?.remove(_homeKey);
    _prefs?.remove(_homeTsKey);
  }

  // ---------- Home cache (doesn't notify listeners) ----------
  void saveHome(String key, List<Track> tracks) {
    homeCache[key] = tracks;
    _homeTs[key] = DateTime.now().millisecondsSinceEpoch;
    try {
      _prefs?.setString(_homeTsKey, jsonEncode(_homeTs));
      _prefs?.setString(
        _homeKey,
        jsonEncode({for (final e in homeCache.entries) e.key: [for (final t in e.value) t.toJson()]}),
      );
    } catch (e) {
      debugPrint('[Mashify] home cache save failed: $e');
    }
  }

  // ---------- Recents ----------
  void addRecent(Track t) {
    recents.removeWhere((x) => x.id == t.id);
    recents.insert(0, t);
    if (recents.length > _maxRecents) recents.removeRange(_maxRecents, recents.length);
    _bump(t);
    _save();
  }

  // ---------- Listening stats (personalized mixes) ----------
  /// A play counts less as it gets older (halves every 3 weeks).
  double _score(PlayStat s) {
    final days = (DateTime.now().millisecondsSinceEpoch - s.last) / 86400000.0;
    return s.plays * math.pow(0.5, days / 21).toDouble();
  }

  void _bump(Track t) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final s = _stats[t.id];
    if (s == null) {
      _stats[t.id] = PlayStat(t, 1, now);
    } else {
      s.plays++;
      s.last = now;
    }
    if (_stats.length > 250) {
      final l = _stats.values.toList()..sort((a, b) => _score(a).compareTo(_score(b)));
      for (final x in l.take(_stats.length - 200)) {
        _stats.remove(x.track.id);
      }
    }
    _againMemo = null;
    try {
      _prefs?.setString(
        _statsKey,
        jsonEncode([for (final s in _stats.values) {'t': s.track.toJson(), 'n': s.plays, 'l': s.last}]),
      );
    } catch (e) {
      debugPrint('[Mashify] stats save failed: $e');
    }
  }

  /// Songs you keep coming back to (played more than once), best first.
  List<Track> listenAgain({int n = 20}) {
    return _againMemo ??= () {
      final l = _stats.values.where((s) => s.plays >= 2).toList()
        ..sort((a, b) => _score(b).compareTo(_score(a)));
      return [for (final s in l.take(n)) s.track];
    }();
  }

  /// Artists you listen to most (played or liked at least twice in total), best first.
  List<String> topArtists({int n = 3}) {
    final m = <String, double>{};
    for (final s in _stats.values) {
      final a = s.track.cleanArtist;
      if (a.isNotEmpty) m[a] = (m[a] ?? 0.0) + _score(s);
    }
    for (final t in liked) {
      final a = t.cleanArtist;
      if (a.isNotEmpty) m[a] = (m[a] ?? 0.0) + 1.0;
    }
    final l = m.entries.where((e) => e.value >= 2.0).toList()..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in l.take(n)) e.key];
  }

  void clearRecents() {
    recents.clear();
    _save();
  }

  // ---------- Playlists ----------
  Playlist? playlist(String id) {
    for (final p in playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  Playlist createPlaylist(String name) {
    final p = Playlist(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name.trim());
    playlists.insert(0, p);
    _save();
    return p;
  }

  void renamePlaylist(String id, String name) {
    playlist(id)?.name = name.trim();
    _save();
  }

  void deletePlaylist(String id) {
    playlists.removeWhere((p) => p.id == id);
    _save();
  }

  bool inPlaylist(String pid, String trackId) => playlist(pid)?.tracks.any((t) => t.id == trackId) ?? false;

  void addToPlaylist(String pid, Track t) {
    final p = playlist(pid);
    if (p == null || p.tracks.any((x) => x.id == t.id)) return;
    p.tracks.add(t);
    _save();
  }

  void removeFromPlaylist(String pid, String trackId) {
    playlist(pid)?.tracks.removeWhere((t) => t.id == trackId);
    _save();
  }

  void removeFromLiked(String trackId) {
    liked.removeWhere((t) => t.id == trackId);
    _save();
  }
}

class LibraryScope extends InheritedNotifier<LibraryController> {
  const LibraryScope({super.key, required LibraryController library, required super.child})
      : super(notifier: library);

  /// Rebuilds when it changes
  static LibraryController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryScope>()!.notifier!;

  /// Only for actions
  static LibraryController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LibraryScope>()!.notifier!;
}

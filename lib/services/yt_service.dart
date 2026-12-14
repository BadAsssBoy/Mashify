import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';
import 'abr.dart';
import 'audio_cache.dart';
import 'power_policy.dart';

/// Search and audio-stream extraction from YouTube.
class YtService {
  final yt = YoutubeExplode();

  /// Tried one at a time. If YouTube blocks one client, the next one works.
  static final _clients = [
    YoutubeApiClient.android,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.ios,
    YoutubeApiClient.tv,
  ];

  // YouTube blocks many simultaneous searches, so background searches run 3 at a time.
  static const _maxConcurrent = 1;
  int _active = 0;
  final _waiters = Queue<Completer<void>>();

  Future<void> _acquire() async {
    if (_active < _maxConcurrent) {
      _active++;
      return;
    }
    final c = Completer<void>();
    _waiters.add(c);
    await c.future; // the slot is handed off
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    } else {
      _active--;
    }
  }

  // If Google blocks the IP, pause searching for a while (more requests make the block worse).
  DateTime? _blockedUntil;
  DateTime _lastBg = DateTime.fromMillisecondsSinceEpoch(0);

  bool get searchBlocked => _blockedUntil != null && DateTime.now().isBefore(_blockedUntil!);

  static bool _isAbuse(Object e) {
    final m = e.toString();
    return m.contains('google_abuse') ||
        m.contains('Redirect limit') ||
        m.contains('sorry/index') ||
        m.contains('SearchPage');
  }

  /// Doesn't retry a search more than twice; when blocked, the circuit breaker turns on.
  /// [priority] = a user-initiated search doesn't wait in line, but still fails while blocked.
  Future<SearchFeed> feed(String query, {bool priority = false, bool music = false}) async {
    if (Platform.isAndroid) return _npFeedLimited(query, priority, music);
    if (searchBlocked) throw SearchBlockedException();
    if (!priority) await _acquire();
    try {
      if (searchBlocked) throw SearchBlockedException();
      if (!priority) {
        // 600ms gap between background requests
        final gap = DateTime.now().difference(_lastBg);
        if (gap < const Duration(milliseconds: 600)) {
          await Future.delayed(const Duration(milliseconds: 600) - gap);
        }
        _lastBg = DateTime.now();
      }
      Object? last;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          return await SearchFeed.start(yt, query);
        } catch (e) {
          last = e;
          debugPrint('[Mashify] search "$query" try ${attempt + 1} failed: ${e.toString().split('\n').first}');
          if (_isAbuse(e)) {
            _blockedUntil = DateTime.now().add(const Duration(minutes: 15));
            debugPrint('[Mashify] Google is limiting this network — search paused 15 min');
            throw SearchBlockedException();
          }
          if (e is FormatException) break; // retrying doesn't help
          await Future.delayed(Duration(milliseconds: 900 * (attempt + 1)));
        }
      }
      throw last!;
    } finally {
      if (!priority) _release();
    }
  }

  /// A song is being resolved, so pause background searches (otherwise the stream link stalls).
  int _playbackBusy = 0;
  void playbackStart() => _playbackBusy++;
  void playbackEnd() {
    if (_playbackBusy > 0) _playbackBusy--;
  }

  Future<SearchFeed> _npFeedLimited(String query, bool priority, bool music) async {
    if (priority) return _npFeed(query, music);
    await _acquire();
    try {
      for (var i = 0; i < 100 && _playbackBusy > 0; i++) {
        await Future.delayed(const Duration(milliseconds: 300));
      }
      await Future.delayed(const Duration(milliseconds: 400));
      return await _npFeed(query, music);
    } finally {
      _release();
    }
  }

  /// Android: search via NewPipe (InnerTube API). At most 2 tries, 1 at a time.
  Future<SearchFeed> _npFeed(String query, [bool music = false]) async {
    Object? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        // music = YouTube Music "Songs" (Topic) search; otherwise "official audio" as before
        final r = await _newPipe.invokeMapMethod<String, dynamic>(
            'search', {'q': (music && attempt == 1) ? '$query official audio' : query, 'music': music && attempt == 0});
        return SearchFeed.fromNp(r ?? const {});
      } catch (e) {
        last = e;
        debugPrint('[Mashify] np search "$query" try ${attempt + 1} failed: ${e.toString().split('\n').first}');
        if (e.toString().contains('ReCaptcha')) {
          _blockedUntil = DateTime.now().add(const Duration(minutes: 5));
          throw SearchBlockedException();
        }
        await Future.delayed(const Duration(milliseconds: 700));
      }
    }
    throw last!;
  }

  Future<List<String>> suggestions(String query) async {
    try {
      return (await yt.search.getQuerySuggestions(query)).take(6).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Video>> search(String query) async {
    final results = await yt.search.search(query);
    // Skip live streams and items with no duration
    return results.where((v) => !v.isLive && v.duration != null).toList();
  }

  /// Returns the best audio stream from each client, one by one.
  /// If the player can't play one, the next is tried.
  Stream<AudioOnlyStreamInfo> audioStreams(VideoId id) async* {
    final seen = <String>{};
    for (var i = 0; i < _clients.length; i++) {
      try {
        final manifest = await yt.videos.streamsClient.getManifest(id, ytClients: [_clients[i]]);
        var audio = manifest.audioOnly.toList();
        // iOS AVPlayer can't play webm/opus, so mp4 (m4a/AAC) is needed
        if (Platform.isIOS) {
          audio = audio.where((s) => s.container == StreamContainer.mp4).toList();
        }
        if (audio.isEmpty) {
          debugPrint('[Mashify] $id client $i: no usable audio');
          continue;
        }
        audio.sort((a, b) => b.bitrate.compareTo(a.bitrate));
        final best = audio.first;
        if (seen.add(best.url.toString())) {
          debugPrint('[Mashify] $id client $i: got ${best.container.name} ${best.bitrate}');
          yield best;
        }
      } catch (e) {
        debugPrint('[Mashify] $id client $i failed: ${e.toString().split('\n').first}');
      }
    }
  }

  // ---------- Android: NewPipe Extractor (Kotlin side) ----------
  static const _newPipe = MethodChannel('sur/newpipe');

  /// Audio streams from NewPipe (best quality first), with the required headers.
  Future<List<NpStream>> _fetchNewPipe(String id) async {
    final raw = await _newPipe.invokeListMethod<Map>('audioStreams', {'id': id}) ?? [];
    return raw
        .map((m) => NpStream(
              url: m['url'] as String,
              mime: (m['mime'] as String?) ?? 'audio/webm',
              bitrate: (m['bitrate'] as num?)?.toInt() ?? 0,
              headers: Map<String, String>.from((m['headers'] as Map?) ?? const {}),
            ))
        .toList();
  }

  final _npCache = <String, _NpEntry>{};
  final _npInflight = <String, Future<List<NpStream>>>{};

  /// Stream links are cached for 2 hours: once resolved, the next play is instant.
  Future<List<NpStream>> newPipeStreams(String id, {bool force = false}) {
    final c = _npCache[id];
    if (!force && c != null && DateTime.now().difference(c.at) < const Duration(minutes: 90)) {
      return Future.value(c.streams);
    }
    if (force) {
      _npInflight.remove(id); // don't join an old request that is stuck
      _npCache.remove(id);
    }
    // Already resolving? Join it instead of starting a second native extraction.
    final running = _npInflight[id];
    if (running != null) return running;
    final sw = Stopwatch()..start();
    late final Future<List<NpStream>> f;
    f = _fetchNewPipe(id).timeout(const Duration(seconds: 30)).then((s) {
      debugPrint('[Mashify] $id newpipe resolved in ${sw.elapsedMilliseconds}ms');
      _npCache[id] = _NpEntry(s, DateTime.now());
      if (_npCache.length > 80) {
        // keep memory bounded: drop the oldest entries
        final old = _npCache.entries.toList()..sort((a, b) => a.value.at.compareTo(b.value.at));
        for (final e in old.take(20)) {
          _npCache.remove(e.key);
        }
      }
      return s;
    }).whenComplete(() {
      if (identical(_npInflight[id], f)) _npInflight.remove(id);
    });
    return _npInflight[id] ??= f;
  }

  final _pfQueue = <String>[];
  var _pfActive = 0;
  DateTime _pfPausedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Resolves links for songs that are on screen but not tapped yet, one at a time in the
  /// background, so tapping one starts playback immediately.
  void prefetchLater(Iterable<String> ids) {
    if (!Platform.isAndroid) return;
    // right after a tap the UI rebuilds and would re-queue every visible card; stay quiet so the
    // tapped song and the next one in the queue resolve at full speed
    if (DateTime.now().isBefore(_pfPausedUntil)) return;
    // Battery Saver / nearly empty battery: only resolve what the user actually taps
    if (PowerPolicy.lowPower) return;
    for (final id in ids) {
      final c = _npCache[id];
      final fresh = c != null && DateTime.now().difference(c.at) < const Duration(minutes: 90);
      if (!fresh && !_pfQueue.contains(id)) _pfQueue.add(id);
    }
    // keep only the most recent requests: older ones scrolled off screen
    if (_pfQueue.length > 10) _pfQueue.removeRange(0, _pfQueue.length - 10);
    _pfPump();
  }

  /// A song was tapped: drop the waiting background work so the tapped song resolves fastest.
  void cancelPrefetch() {
    _pfQueue.clear();
    _pfPausedUntil = DateTime.now().add(const Duration(seconds: 10));
  }

  void _pfPump() {
    while (_pfActive < 1 && _pfQueue.isNotEmpty) {
      final id = _pfQueue.removeAt(0);
      _pfActive++;
      newPipeStreams(id).then<void>((s) => _headOf(id, s), onError: (_) {}).whenComplete(() {
        _pfActive--;
        _pfPump();
      });
    }
  }

  /// After a link is ready: also download the first bytes, so the song starts without waiting.
  Future<void> _headOf(String id, List<NpStream> streams) async {
    if (streams.isEmpty || PowerPolicy.lowPower) return;
    await AudioCache.prefetchHead(id, Abr.order(streams).first);
  }

  /// Link + first bytes of the next song in the queue (Android).
  void prefetchWithHead(String id) {
    if (!Platform.isAndroid) return;
    newPipeStreams(id).then<void>((s) => _headOf(id, s), onError: (_) {});
  }

  /// Resolves the next song's link in advance (Android).
  void prefetch(String id) {
    if (!Platform.isAndroid) return;
    newPipeStreams(id).then((_) {}, onError: (_) {});
  }

  /// Checks whether the library can download the audio, by fetching a few bytes first.
  Future<bool> probe(AudioOnlyStreamInfo info) async {
    try {
      final first = await yt.videos.streamsClient
          .get(info)
          .first
          .timeout(const Duration(seconds: 12));
      debugPrint('[Mashify] probe ok: ${first.length} bytes');
      return true;
    } catch (e) {
      debugPrint('[Mashify] probe failed: ${e.toString().split('\n').first}');
      return false;
    }
  }

  void dispose() => yt.close();
}

class SearchBlockedException implements Exception {
  @override
  String toString() => 'SearchBlockedException: Google is limiting this network';
}

class _NpEntry {
  _NpEntry(this.streams, this.at);

  final List<NpStream> streams;
  final DateTime at;
}

class NpStream {
  const NpStream({required this.url, required this.mime, required this.bitrate, required this.headers});

  final String url;
  final String mime;
  final int bitrate;
  final Map<String, String> headers;
}

/// The library downloads the audio bytes itself and hands them to the player.
/// (YouTube blocks the player's direct request, but accepts the library's request.)
class YtAudioSource extends StreamAudioSource {
  YtAudioSource(this._yt, this._info, {super.tag});

  final YoutubeExplode _yt;
  final AudioOnlyStreamInfo _info;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final total = _info.size.totalBytes;
    final from = start ?? 0;
    final to = (end ?? total).clamp(from, total).toInt();
    return StreamAudioResponse(
      sourceLength: total,
      contentLength: to - from,
      offset: from,
      stream: _slice(_yt.videos.streamsClient.get(_info), from, to),
      contentType: _info.container == StreamContainer.mp4 ? 'audio/mp4' : 'audio/webm',
    );
  }

  /// On seek, skips bytes from the start and returns just the needed part.
  static Stream<List<int>> _slice(Stream<List<int>> src, int start, int end) async* {
    var pos = 0;
    try {
      await for (final chunk in src) {
        final cs = pos;
        final ce = pos + chunk.length;
        pos = ce;
        if (ce <= start) continue;
        final s = start > cs ? start - cs : 0;
        final e = end < ce ? end - cs : chunk.length;
        if (s < e) yield chunk.sublist(s, e);
        if (ce >= end) break;
      }
    } catch (e) {
      debugPrint('[Mashify] download error at byte $pos: ${e.toString().split('\n').first}');
      rethrow;
    }
  }
}

/// Loads the next page of a search result when scrolling down (infinite scroll).
class SearchFeed {
  SearchFeed._();

  VideoSearchList? _page;
  String? _npToken;
  bool _np = false;
  final items = <Track>[];
  final _seen = <String>{};
  bool exhausted = false;

  static Future<SearchFeed> start(YoutubeExplode yt, String query) async {
    final f = SearchFeed._();
    f._page = await yt.search.search(query);
    f._add(f._page!);
    return f;
  }

  static SearchFeed fromNp(Map<dynamic, dynamic> r) {
    final f = SearchFeed._().._np = true;
    f._addNp(r);
    return f;
  }

  void _addNp(Map<dynamic, dynamic> r) {
    _npToken = r['next'] as String?;
    for (final m in (r['items'] as List? ?? const [])) {
      final j = Map<String, dynamic>.from(m as Map);
      final id = j['id'] as String;
      if (id.isEmpty || !_seen.add(id)) continue;
      items.add(Track(
        id: id,
        title: j['title'] as String,
        author: (j['author'] as String?) ?? '',
        durationMs: (j['d'] as num?)?.toInt(),
      ));
    }
    if (_npToken == null) exhausted = true;
  }

  void _add(Iterable<Video> vs) {
    for (final v in vs) {
      if (v.isLive || v.duration == null) continue;
      if (_seen.add(v.id.value)) items.add(Track.fromVideo(v));
    }
  }

  /// Puts [tracks] at the top (skipping ones already listed).
  void prepend(Iterable<Track> tracks) {
    final add = [for (final t in tracks) if (_seen.add(t.id)) t];
    items.insertAll(0, add);
  }

  /// True if new songs were found.
  Future<bool> more() async {
    if (exhausted) return false;
    if (_np) {
      try {
        final r = await YtService._newPipe
            .invokeMapMethod<String, dynamic>('searchMore', {'token': _npToken});
        final before = items.length;
        _addNp(r ?? const {});
        return items.length > before;
      } catch (_) {
        exhausted = true;
        return false;
      }
    }
    try {
      final next = await _page!.nextPage();
      if (next == null || next.isEmpty) {
        exhausted = true;
        return false;
      }
      _page = next;
      final before = items.length;
      _add(next);
      return items.length > before;
    } catch (_) {
      exhausted = true;
      return false;
    }
  }
}

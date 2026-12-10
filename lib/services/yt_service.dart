import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';

/// YouTube theke search ar audio stream ber korar kaj.
class YtService {
  final yt = YoutubeExplode();

  /// Ekta ekta kore try kora hoy. YouTube kono client block korle porer ta kaj korbe.
  static final _clients = [
    YoutubeApiClient.android,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.ios,
    YoutubeApiClient.tv,
  ];

  // Ekshathe onek search pathale YouTube block kore — background search gulo 3 ta kore.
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
    await c.future; // slot hand-off hoye ashe
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    } else {
      _active--;
    }
  }

  // Google IP block korle kichukkhon search bondho rakhi (aro request pathale block barhe).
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

  /// Search 2 bar-er beshi try kore na; block dhorle circuit breaker on.
  /// [priority] = user nije search korle line e darabe na, kintu block thakle o fail.
  Future<SearchFeed> feed(String query, {bool priority = false, bool music = false}) async {
    if (Platform.isAndroid) return _npFeedLimited(query, priority, music);
    if (searchBlocked) throw SearchBlockedException();
    if (!priority) await _acquire();
    try {
      if (searchBlocked) throw SearchBlockedException();
      if (!priority) {
        // background request gulor majhe 600ms gap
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
          if (e is FormatException) break; // retry kore lav nei
          await Future.delayed(Duration(milliseconds: 900 * (attempt + 1)));
        }
      }
      throw last!;
    } finally {
      if (!priority) _release();
    }
  }

  /// Gaan resolve hocche mane background search ekhon thamo (nahole stream link atke jay).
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

  /// Android: NewPipe (InnerTube API) diye search. Max 2 try, 1 ta ekshathe.
  Future<SearchFeed> _npFeed(String query, [bool music = false]) async {
    Object? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        // music = YouTube Music "Songs" (Topic) search; na hole ager moto "official audio"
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
    // Live stream ar duration chara item bad
    return results.where((v) => !v.isLive && v.duration != null).toList();
  }

  /// Protiti client theke paowa best audio stream ekta ekta kore dey.
  /// Player ekta play korte na parle porer ta try kore.
  Stream<AudioOnlyStreamInfo> audioStreams(VideoId id) async* {
    final seen = <String>{};
    for (var i = 0; i < _clients.length; i++) {
      try {
        final manifest = await yt.videos.streamsClient.getManifest(id, ytClients: [_clients[i]]);
        var audio = manifest.audioOnly.toList();
        // iOS AVPlayer webm/opus play kore na, tai mp4 (m4a/AAC) lagbe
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

  /// NewPipe theke audio stream gulo (best quality age), sathe dorkari headers.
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

  /// Stream link 2 ghonta cache thake — ekbar resolve hole porer bar sathe sathe baje.
  Future<List<NpStream>> newPipeStreams(String id, {bool force = false}) {
    final c = _npCache[id];
    if (!force && c != null && DateTime.now().difference(c.at) < const Duration(minutes: 40)) {
      return Future.value(c.streams);
    }
    if (force) {
      _npInflight.remove(id); // atke thaka purono request e join korbo na
      _npCache.remove(id);
    }
    final sw = Stopwatch()..start();
    late final Future<List<NpStream>> f;
    f = _fetchNewPipe(id).timeout(const Duration(seconds: 30)).then((s) {
      debugPrint('[Mashify] $id newpipe resolved in ${sw.elapsedMilliseconds}ms');
      _npCache[id] = _NpEntry(s, DateTime.now());
      return s;
    }).whenComplete(() {
      if (identical(_npInflight[id], f)) _npInflight.remove(id);
    });
    return _npInflight[id] ??= f;
  }

  /// Porer gaan age theke resolve kore rakhi (Android).
  void prefetch(String id) {
    if (!Platform.isAndroid) return;
    newPipeStreams(id).then((_) {}, onError: (_) {});
  }

  /// Library nije audio download korte pare kina, prothom kichu byte niye dekhe.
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

/// Audio bytes library nije download kore player ke dey.
/// (YouTube player er sorasori request block kore, kintu library er request ney.)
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

  /// Seek korle shuru theke porjonto bytes bad diye dorkari ongsho dey.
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

/// Search result + niche scroll korle porer page load kora (infinite scroll).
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

  /// Notun gaan pawa gele true.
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

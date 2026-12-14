import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/transliterate.dart';
import '../core/transliterate_ur.dart';
import '../models/track.dart';

class LyricLine {
  const LyricLine(this.time, this.text);

  final Duration time;
  final String text;
}

class Lyrics {
  const Lyrics({this.synced = const [], this.plain, this.offsetMs = 0});

  final List<LyricLine> synced;
  final String? plain;

  /// Shows lyrics slightly later in the video when it has an intro (auto estimate).
  final int offsetMs;

  bool get hasSynced => synced.isNotEmpty;
}

/// Lyrics from LRCLIB (lrclib.net): free, with synced (live) lyrics.
/// Most English/Hindi songs are available, and some Bangla ones too.
class LyricsService {
  static final Map<String, Lyrics?> _cache = {};

  static final _bracket = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final _feat = RegExp(r'\b(feat|ft|featuring)\b\.?.*$', caseSensitive: false);
  static final _lrc = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');

  static final _inflight = <String, Future<Lyrics?>>{};

  /// Can be called as playback starts (or earlier); calling it twice only hits the network once.
  static Future<Lyrics?> fetch(Track t) {
    if (_cache.containsKey(t.id)) return Future.value(_cache[t.id]);
    return _inflight[t.id] ??= _fetch(t).whenComplete(() => _inflight.remove(t.id));
  }

  /// Fetches ahead of time. After a network error it tries once more a bit later.
  static void warm(Track t, {int tries = 2}) {
    fetch(t).then<void>((_) {}, onError: (Object _) {
      if (tries <= 1) return;
      Future<void>.delayed(const Duration(seconds: 8), () => warm(t, tries: tries - 1));
    });
  }

  static Future<Lyrics?> _fetch(Track t) async {
    Lyrics? result;
    // Captions are fetched together with LRCLIB, so there's no waiting in sequence
    final captions = _captionsRaw(t);
    try {
      result = await _lookup(t);
      if (result != null) result = await _finish(result);
      if (result != null && result.hasSynced) {
        final off = await _captionOffset(t, result, captions);
        if (off != 0) {
          result = Lyrics(synced: result.synced, plain: result.plain, offsetMs: off);
        }
      }
    } catch (e) {
      debugPrint('[Mashify] lyrics failed: $e');
      rethrow; // network error: don't cache, so it can be retried
    }
    _cache[t.id] = result;
    return result;
  }

  static final _noise = RegExp(
      r'\b(official|lyrics?|lyrical|video|audio|full|song|songs|hd|4k|mv|music|new|version|status|with|reels?|hq)\b',
      caseSensitive: false);

  static String _clean(String s) => s
      .replaceAll(_bracket, ' ')
      .replaceAll(_feat, ' ')
      .replaceAll(_noise, ' ')
      .replaceAll(RegExp(r'[|_]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Future<Lyrics?> _lookup(Track t) async {
    final rawTitle = t.cleanTitle;
    var title = _clean(rawTitle.split('|').first);
    var artist = _clean(t.cleanArtist);
    // "Artist - Song" format
    final dash = rawTitle.split('|').first.split(RegExp(r'\s[-–]\s'));
    var alt = '';
    if (dash.length >= 2) {
      artist = _clean(dash.first);
      alt = _clean(dash.sublist(1).join(' '));
    }
    final songOnly = alt.isNotEmpty ? alt : title;
    final dur = t.duration?.inSeconds;

    // For Bangla/Hindi/Urdu script, also search with English letters
    String rom(String x) => hasIndicScript(x) ? romanize(x) : x;

    final searches = <Map<String, String>>[
      {'track_name': songOnly, 'artist_name': artist},
      {'q': '$songOnly $artist'},
      {'q': songOnly},
      if (alt.isNotEmpty) {'q': title},
      if (hasIndicScript('$songOnly $artist')) {'q': rom('$songOnly $artist')},
      if (hasIndicScript(songOnly)) {'q': rom(songOnly)},
      // last resort: only the first 3 words
      {'q': songOnly.split(' ').take(3).join(' ')},
    ];

    // First an exact match (/api/get): song + artist + duration (±2s). If it matches, it is the most accurate,
    // since Spotify/YT Music also provide timing for "this exact recording".
    if (dur != null && artist.isNotEmpty) {
      for (final name in {title, songOnly}) {
        if (name.trim().isEmpty) continue;
        final g = await _get({'track_name': name, 'artist_name': artist, 'duration': '$dur'});
        final d = (g?['duration'] as num?)?.toInt();
        final syn = ((g?['syncedLyrics'] as String?) ?? '').trim();
        if (g != null && syn.isNotEmpty && d != null && (d - dur).abs() <= 2) {
          final ls = _parse(syn);
          if (ls.isNotEmpty) {
            debugPrint('[Mashify] lyrics EXACT "${g['trackName']}" (${d}s vs video ${dur}s)');
            return Lyrics(synced: ls, plain: g['plainLyrics'] as String?);
          }
        }
      }
    }

    // Run all queries at once, then pick the one whose duration is closest to the video's
    final seen = <String>{};
    final jobs = <Future<List<Map<String, dynamic>>>>[];
    var failed = 0;
    for (final params in searches) {
      final key = params.entries.map((e) => '${e.key}=${e.value}').join('&');
      if (params.values.every((v) => v.trim().isEmpty) || !seen.add(key)) continue;
      jobs.add(_search(params).catchError((Object e) {
        failed++;
        return <Map<String, dynamic>>[];
      }));
    }
    final results = await Future.wait(jobs);
    final ids = <Object?>{};
    var all = <Map<String, dynamic>>[
      for (final list in results)
        for (final r in list)
          if (ids.add(r['id'] ?? '${r['trackName']}|${r['duration']}')) r,
    ];
    // all requests failed = no internet; don't cache "not found"
    if (all.isEmpty && failed > 0 && failed == jobs.length) throw const HttpException('lyrics: network error');

    // Drop results for a different song: a close duration alone isn't enough
    // (e.g. "Eka Eka" must not get the lyrics of "Eka wassak").
    final segs = <String>{
      for (final x in rawTitle.split(RegExp(r'[|\-–]'))) _clean(x),
      title,
      songOnly,
      alt,
    }..removeWhere((e) => e.trim().isEmpty);
    for (final x in segs.toList()) {
      if (hasIndicScript(x)) segs.add(romanize(x));
    }
    final artistNorm = _norm(artist);
    final before = all.length;
    all = [
      for (final r in all)
        if (!_variantMismatch('${r['trackName'] ?? ''}', rawTitle) &&
            (_nameMatches('${r['trackName'] ?? ''}', segs) ||
                (artistNorm.length >= 3 &&
                    _norm('${r['artistName'] ?? ''}').contains(artistNorm) &&
                    dur != null &&
                    r['duration'] != null &&
                    ((r['duration'] as num).toInt() - dur).abs() <= 3)))
          r,
    ];
    debugPrint('[Mashify] lyrics name filter: $before -> ${all.length}');

    // Many people upload different timings for the same song, so a matching duration
    // doesn't guarantee matching timing. Of all synced lyrics with a close duration (<=10s),
    // I take the one with the median start time, which drops outliers (very late/early).
    Map<String, dynamic>? hit;
    final near = [
      for (final r in all)
        if (((r['syncedLyrics'] as String?) ?? '').trim().isNotEmpty &&
            (dur == null || r['duration'] == null || ((r['duration'] as num).toInt() - dur).abs() <= 10))
          r,
    ];
    var parsed = <(Map<String, dynamic>, List<LyricLine>)>[
      for (final r in near) (r, _parse(r['syncedLyrics'] as String)),
    ].where((e) => e.$2.isNotEmpty).toList();
    // If some are very close in duration (<=3s), use only those: a closer match means more accurate sync
    if (dur != null) {
      final tight = [
        for (final e in parsed)
          if (e.$1['duration'] != null && ((e.$1['duration'] as num).toInt() - dur).abs() <= 3) e,
      ];
      if (tight.isNotEmpty) parsed = tight;
    }
    debugPrint('[Mashify] lyrics for "${t.title}" (video ${dur}s): ${all.length} candidates, ${parsed.length} near');
    for (final e in parsed) {
      debugPrint('[Mashify]   near: "${e.$1['trackName']}" (${e.$1['duration']}s) '
          'first line ${e.$2.first.time.inMilliseconds / 1000}s, last ${e.$2.last.time.inSeconds}s');
    }
    List<LyricLine>? lines;
    if (parsed.length >= 3) {
      parsed.sort((x, y) => x.$2.first.time.compareTo(y.$2.first.time));
      final m = parsed[(parsed.length - 1) ~/ 2];
      hit = m.$1;
      lines = m.$2;
    } else if (parsed.isNotEmpty) {
      parsed.sort((x, y) {
        int diff(Map<String, dynamic> r) =>
            (dur == null || r['duration'] == null) ? 0 : ((r['duration'] as num).toInt() - dur).abs();
        return diff(x.$1).compareTo(diff(y.$1));
      });
      hit = parsed.first.$1;
      lines = parsed.first.$2;
    } else {
      hit = _pick(all, dur, 20, synced: true);
      if (hit != null) lines = _parse(hit['syncedLyrics'] as String);
    }
    if (hit != null && lines != null && lines.isNotEmpty) {
      debugPrint('[Mashify] lyrics PICKED "${hit['trackName']}" (${hit['duration']}s), '
          'first line ${lines.first.time.inMilliseconds / 1000}s');
      return Lyrics(synced: lines, plain: hit['plainLyrics'] as String?);
    }
    // if there is no synced version, use plain lyrics
    final plain = _pick(all, dur, 25, synced: false);
    if (plain != null) return Lyrics(plain: plain['plainLyrics'] as String);
    return null;
  }

  /// If the video's and the lyrics' durations differ (3-20s), assume the difference is at the start,
  /// so shift the lyrics' timing by that amount.
  static int _autoOffset(Map<String, dynamic> hit, int? dur) {
    final d = (hit['duration'] as num?)?.toInt();
    if (dur == null || d == null) return 0;
    final diff = dur - d; // + = video is longer (intro), - = video is shorter
    return (diff.abs() >= 3 && diff.abs() <= 20) ? diff * 1000 : 0;
  }

  /// The result with the closest duration (for synced: true, syncedLyrics must exist).
  static Map<String, dynamic>? _pick(List<Map<String, dynamic>> list, int? dur, int tol,
      {required bool synced}) {
    Map<String, dynamic>? best;
    var bestDiff = 1 << 30;
    for (final r in list) {
      final text = ((synced ? r['syncedLyrics'] : r['plainLyrics']) as String?)?.trim() ?? '';
      if (text.isEmpty) continue;
      final d = (r['duration'] as num?)?.toInt();
      final diff = (dur == null || d == null) ? 0 : (d - dur).abs();
      if (diff < bestDiff) {
        best = r;
        bestDiff = diff;
      }
    }
    return (best != null && bestDiff <= tol) ? best : null;
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  static final _variantRe = RegExp(
      r'lo-?fi|remix|reprise|slowed|reverb|sped ?up|instrumental|karaoke|cover|acoustic|unplugged|mashup|8d|bass boosted|\blive\b',
      caseSensitive: false);

  /// True if the candidate is a different version (lofi, remix, acoustic...) than the video:
  /// such versions have different timing even when the name and duration look close.
  static bool _variantMismatch(String candidate, String videoTitle) {
    final want = _variantRe.allMatches(videoTitle).map((m) => m.group(0)!.toLowerCase().replaceAll('-', '')).toSet();
    for (final m in _variantRe.allMatches(candidate)) {
      if (!want.contains(m.group(0)!.toLowerCase().replaceAll('-', ''))) return true;
    }
    return false;
  }

  /// A fragment like "New Version" / "Female Version" says nothing about which song it is.
  static bool _isGeneric(String x) {
    final w = x.toLowerCase().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    return w.length <= 3 && w.contains('version');
  }

  /// 1.0 = identical, based on edit distance (order matters, unlike a word-overlap score).
  static double _similarity(String a, String b) {
    if (a == b) return 1;
    final n = a.length, m = b.length;
    var prev = List<int>.generate(m + 1, (j) => j);
    for (var i = 1; i <= n; i++) {
      final cur = List<int>.filled(m + 1, 0)..[0] = i;
      for (var j = 1; j <= m; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
      }
      prev = cur;
    }
    return 1 - prev[m] / (n > m ? n : m);
  }

  /// True if a LRCLIB track name is the same song as one of the title parts.
  /// The candidate must equal a title part (after dropping brackets, "feat." and filler words),
  /// so "California Dreaming" does not match "Dreaming" and "Ami Ek Jajabar" does not match "Ek Ami".
  static bool _nameMatches(String candidate, Set<String> segs) {
    final c = _clean(candidate.replaceAll('&quot;', '"'));
    final parts = <String>{
      c,
      for (final x in c.split(RegExp(r'\s[-–]\s|\|'))) x.trim(),
    }..removeWhere((e) => e.isEmpty);
    final segNorms = {for (final x in segs) if (!_isGeneric(x)) _norm(x)}..remove('');
    for (final part in parts) {
      if (_isGeneric(part)) continue;
      final pn = _norm(part);
      if (pn.length < 2) continue;
      if (segNorms.contains(pn)) return true;
      // a longer title that contains the whole candidate name ("Arijit Singh Tum Hi Ho" -> "Tum Hi Ho")
      if (pn.length >= 6 && segNorms.any((sn) => sn.contains(pn))) return true;
      // spelling variants only ("Kaar Jonne" / "Kar Jonne"): almost the same letters in the same order
      if (pn.length >= 5 && segNorms.any((sn) => sn.length >= 5 && _similarity(pn, sn) >= 0.86)) return true;
    }
    return false;
  }

  static Future<Map<String, dynamic>?> _get(Map<String, String> params) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.https('lrclib.net', '/api/get', params);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify/1.2 (personal player)');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final body = await res.transform(utf8.decoder).join();
      final j = jsonDecode(body);
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<Map<String, dynamic>>> _search(Map<String, String> params) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.https('lrclib.net', '/api/search', params);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify/1.2 (personal player)');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw HttpException('lrclib ${res.statusCode}');
      }
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 12));
      final data = jsonDecode(body);
      if (data is! List) return const [];
      return [for (final e in data) if (e is Map) Map<String, dynamic>.from(e)];
    } finally {
      client.close(force: true);
    }
  }

  // ---------- Romanize (Urdu / Hindi / Bangla -> English letters) ----------
  /// Urdu lyric lines via Google transliteration (better quality), otherwise the offline fallback.
  static Future<void> _online(List<String> lines, Map<String, String> out) async {
    var next = 0;
    Future<void> worker() async {
      while (next < lines.length) {
        final line = lines[next++];
        try {
          final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
          try {
            final uri = Uri.https('translate.googleapis.com', '/translate_a/single',
                {'client': 'gtx', 'sl': 'auto', 'tl': 'en', 'dt': ['t', 'rm'], 'q': line});
            final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
            final res = await req.close().timeout(const Duration(seconds: 8));
            if (res.statusCode != 200) {
              await res.drain<void>();
              continue;
            }
            final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
            final d = jsonDecode(body);
            final sb = StringBuffer();
            for (final seg in (d[0] as List)) {
              if (seg is List && seg.length > 3 && seg[3] is String) sb.write(seg[3]);
            }
            final r = sb.toString().trim();
            if (r.isNotEmpty && !hasIndicScript(r)) out[line] = r[0].toUpperCase() + r.substring(1);
          } finally {
            client.close(force: true);
          }
        } catch (_) {/* falls back to the offline version */}
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  // ---------- Per-song sync offset (ms) ----------
  static Map<String, int>? _offsets;
  static const _offKey = 'mashify_lyric_offsets_v1';

  static Future<Map<String, int>> _loadOffsets() async {
    if (_offsets != null) return _offsets!;
    final m = <String, int>{};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_offKey);
      if (raw != null) {
        (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) => m[k] = (v as num).toInt());
      }
    } catch (_) {}
    return _offsets = m;
  }

  /// Positive = show the lyrics later, negative = show them earlier.
  static Future<int> offsetFor(String id) async => (await _loadOffsets())[id] ?? 0;

  static Future<void> setOffset(String id, int ms) async {
    final m = await _loadOffsets();
    if (ms == 0) {
      m.remove(id);
    } else {
      m[id] = ms;
    }
    try {
      await (await SharedPreferences.getInstance()).setString(_offKey, jsonEncode(m));
    } catch (_) {}
  }

  // ---------- Auto sync using captions ----------
  static const _np = MethodChannel('sur/newpipe');
  static final _vttTime = RegExp(r'(?:(\d+):)?(\d+):(\d+)[.,](\d+)\s*-->');
  static final _tag = RegExp(r'<[^>]+>');

  /// Cue start times (seconds) from a VTT. Cues like [Music] and ♪ are ignored.
  static List<double> _cueStarts(String vtt) {
    final out = <double>[];
    final lines = vtt.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final m = _vttTime.firstMatch(lines[i]);
      if (m == null) continue;
      final start = (int.tryParse(m.group(1) ?? '0') ?? 0) * 3600 +
          int.parse(m.group(2)!) * 60 +
          int.parse(m.group(3)!) +
          int.parse(m.group(4)!.padRight(3, '0').substring(0, 3)) / 1000;
      final text = StringBuffer();
      for (var k = i + 1; k < lines.length && lines[k].trim().isNotEmpty && !_vttTime.hasMatch(lines[k]); k++) {
        text.write('${lines[k].replaceAll(_tag, '')} ');
      }
      final t = text.toString().trim();
      if (t.isEmpty || RegExp(r'^[\[\(♪♫\s].*[\]\)♪♫\s]$').hasMatch(t) && t.length < 20) continue;
      out.add(start);
    }
    return out;
  }

  /// Finds how much shift is needed to align the LRC times with the video's caption times (ms).
  /// Returns 0 (does nothing) if the difference isn't clear.
  static Future<Map<String, dynamic>?> _captionsRaw(Track t) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _np
          .invokeMapMethod<String, dynamic>('captions', {'id': t.id}).timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('[Mashify] captions failed: ${e.toString().split('\n').first}');
      return null;
    }
  }

  static Future<int> _captionOffset(Track t, Lyrics l, Future<Map<String, dynamic>?> pending) async {
    if (!Platform.isAndroid) return 0;
    try {
      final r = await pending;
      final text = r?['text'] as String?;
      if (text == null || text.isEmpty) {
        debugPrint('[Mashify] captions: none for ${t.id}');
        return 0;
      }
      final cues = _cueStarts(text)..sort();
      final lines = [for (final x in l.synced) if (x.text.trim().isNotEmpty) x.time.inMilliseconds / 1000];
      if (cues.length < 4 || lines.length < 4) {
        debugPrint('[Mashify] captions: too few cues (${cues.length}) / lines (${lines.length})');
        return 0;
      }
      // Try every shift and see which one makes the lines best match the caption cues
      double score(double d) {
        var sum = 0.0;
        for (final l in lines) {
          final x = l + d;
          var best = 4.0;
          for (final c in cues) {
            final diff = (c - x).abs();
            if (diff < best) best = diff;
          }
          sum += best;
        }
        return sum / lines.length;
      }

      final scores = <double, double>{};
      for (var d = -45.0; d <= 45.0; d += 0.5) {
        scores[d] = score(d);
      }
      final best = scores.entries.reduce((a, b) => a.value <= b.value ? a : b);
      final sorted = scores.values.toList()..sort();
      final median = sorted[sorted.length ~/ 2];
      final s0 = scores[0.0]!;
      debugPrint('[Mashify] captions lang=${r?['lang']} auto=${r?['auto']} cues=${cues.length} '
          'first=${cues.first}s | lyrics first=${lines.first}s | best shift ${best.key}s '
          '(score ${best.value.toStringAsFixed(2)}, no-shift ${s0.toStringAsFixed(2)}, median ${median.toStringAsFixed(2)})');
      // Auto captions always start ~3s late, so subtract that
      final lag = (r?['auto'] == true) ? 3.0 : 0.0;
      final d = best.key > 0 ? best.key - lag : best.key - lag;
      final clearlyBetter = best.value <= 0.7 * s0 && best.value <= 0.7 * median && best.value < 2.2;
      // A small shift (<6s) may just be ASR noise, so only fix large shifts
      if (!clearlyBetter || best.key.abs() < 6) return 0;
      debugPrint('[Mashify] captions: auto sync ${d.toStringAsFixed(1)}s');
      return (d * 1000).round();
    } catch (e) {
      debugPrint('[Mashify] captions failed: ${e.toString().split('\n').first}');
      return 0;
    }
  }

  static bool _hasBengali(String s) => s.codeUnits.any((c) => c >= 0x0980 && c <= 0x09FF);

  /// Every line in English letters. Urdu (Arabic script) online, the rest offline.
  static Future<Lyrics> _finish(Lyrics l) async {
    final plainLines = l.plain?.split('\n') ?? const <String>[];
    final arabic = <String>{
      for (final s in l.synced) if (hasArabicScript(s.text)) s.text,
      for (final p in plainLines) if (hasArabicScript(p)) p,
    }.take(140).toList();
    final map = <String, String>{};
    if (arabic.isNotEmpty) await _online(arabic, map);
    // Bangla stays in Bangla; every other language (Hindi, Urdu ...) becomes English letters
    String conv(String s) => _hasBengali(s) ? s : (map[s] ?? romanizeLine(s));
    return Lyrics(
      offsetMs: l.offsetMs,
      synced: [for (final s in l.synced) LyricLine(s.time, conv(s.text))],
      plain: l.plain == null ? null : plainLines.map(conv).join('\n'),
    );
  }

  static List<LyricLine> _parse(String lrc) {
    final out = <LyricLine>[];
    for (final raw in lrc.split('\n')) {
      final matches = _lrc.allMatches(raw).toList();
      if (matches.isEmpty) continue;
      final text = raw.substring(matches.last.end).trim();
      for (final m in matches) {
        final min = int.parse(m.group(1)!);
        final sec = double.parse(m.group(2)!);
        out.add(LyricLine(Duration(milliseconds: ((min * 60 + sec) * 1000).round()), text));
      }
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }
}

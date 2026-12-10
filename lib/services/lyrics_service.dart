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

  /// Video te intro thakle lyrics ke ekhane-tuku deri kore dekhano (auto estimate).
  final int offsetMs;

  bool get hasSynced => synced.isNotEmpty;
}

/// Lyrics LRCLIB (lrclib.net) theke — free, synced (live) lyrics dey.
/// Beshirbhag English/Hindi gaan pawa jay, kichu Bangla gaan o.
class LyricsService {
  static final Map<String, Lyrics?> _cache = {};

  static final _bracket = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final _feat = RegExp(r'\b(feat|ft|featuring)\b\.?.*$', caseSensitive: false);
  static final _lrc = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');

  static final _inflight = <String, Future<Lyrics?>>{};

  /// Gaan baja shuru hoar sathe sathe (ba age theke) chalano jay — duibar chalale ekbar-i network e jay.
  static Future<Lyrics?> fetch(Track t) {
    if (_cache.containsKey(t.id)) return Future.value(_cache[t.id]);
    return _inflight[t.id] ??= _fetch(t).whenComplete(() => _inflight.remove(t.id));
  }

  static Future<Lyrics?> _fetch(Track t) async {
    Lyrics? result;
    // Caption LRCLIB er sathe ekshathe ane — ager moto line e opekkha korte hoy na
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
      rethrow; // network error — cache korbo na, abar try kora jabe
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

    // Bangla/Hindi/Urdu script hole English letter e o khuji
    String rom(String x) => hasIndicScript(x) ? romanize(x) : x;

    final searches = <Map<String, String>>[
      {'track_name': songOnly, 'artist_name': artist},
      {'q': '$songOnly $artist'},
      {'q': songOnly},
      if (alt.isNotEmpty) {'q': title},
      if (hasIndicScript('$songOnly $artist')) {'q': rom('$songOnly $artist')},
      if (hasIndicScript(songOnly)) {'q': rom(songOnly)},
      // shesh bhorsha: shudhu prothom 3 ta shobdo
      {'q': songOnly.split(' ').take(3).join(' ')},
    ];

    // Age exact-match (/api/get): gaan + artist + duration (±2s) mille shetai shobcheye nirbhul,
    // Spotify/YT Music o ekei vabe "ei recording er" timing dey.
    if (dur != null && artist.isNotEmpty) {
      for (final name in {songOnly, title}) {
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

    // Shob query ekshathe — tarpor video r duration er shathe sobcheye mile jeta seta nei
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
    final all = <Map<String, dynamic>>[
      for (final list in results)
        for (final r in list)
          if (ids.add(r['id'] ?? '${r['trackName']}|${r['duration']}')) r,
    ];
    // sob request fail = net nei, "not found" cache korbo na
    if (all.isEmpty && failed > 0 && failed == jobs.length) throw const HttpException('lyrics: network error');

    // Ekoi gaan er onek jon alada alada timing diye lyrics dey, tai duration mile gelei
    // timing thik hoy na. Kachhakachhi duration er (<=10s) sob synced lyrics theke
    // majhkhaner (median) shuru-er shomoy wala ta nichhi — outlier (onek deri/age) bad jabe.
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
    // Duration ekdom kachhakachhi (<=3s) thakle shudhu oigulo — beshi mil = beshi nirbhul sync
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
    // synced na pele plain lyrics
    final plain = _pick(all, dur, 25, synced: false);
    if (plain != null) return Lyrics(plain: plain['plainLyrics'] as String);
    return null;
  }

  /// Video r lyrics er duration alada hole (3-20s) dhore nei fark ta shurur dike,
  /// tai lyrics er shomoy oi poriman sorai.
  static int _autoOffset(Map<String, dynamic> hit, int? dur) {
    final d = (hit['duration'] as num?)?.toInt();
    if (dur == null || d == null) return 0;
    final diff = dur - d; // + = video lomba (intro), - = video chhoto
    return (diff.abs() >= 3 && diff.abs() <= 20) ? diff * 1000 : 0;
  }

  /// Duration sobcheye kachhakachhi result ta (synced: true hole syncedLyrics thaka dorkar).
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
  /// Urdu lyric line gulo Google-er transliteration diye (valo quality), na hole offline fallback.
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
        } catch (_) {/* offline fallback use hobe */}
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

  /// Positive = lyrics der ekhon aro deri te dekhabe, negative = age dekhabe.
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

  // ---------- Caption diye auto sync ----------
  static const _np = MethodChannel('sur/newpipe');
  static final _vttTime = RegExp(r'(?:(\d+):)?(\d+):(\d+)[.,](\d+)\s*-->');
  static final _tag = RegExp(r'<[^>]+>');

  /// VTT theke cue shuru-r shomoy (sec). [Music], ♪ shudhu ei dhoroner cue bad.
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

  /// Video r caption r shomoy er shathe LRC er shomoy mili'e kototuku shift dorkar ber kore (ms).
  /// Fark ta spasto na hole 0 (kichu kori na).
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
      // Shob line er shomoy sorie sorie dekhi kon fark e caption er cue gulor shathe sobcheye mile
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
      // Auto caption shobshomoy ~3s pore shuru hoy, tai oi poriman bad dei
      final lag = (r?['auto'] == true) ? 3.0 : 0.0;
      final d = best.key > 0 ? best.key - lag : best.key - lag;
      final clearlyBetter = best.value <= 0.7 * s0 && best.value <= 0.7 * median && best.value < 2.2;
      // Chhoto fark (<6s) ASR er noise hote pare — shudhu boro fark thik kori
      if (!clearlyBetter || best.key.abs() < 6) return 0;
      debugPrint('[Mashify] captions: auto sync ${d.toStringAsFixed(1)}s');
      return (d * 1000).round();
    } catch (e) {
      debugPrint('[Mashify] captions failed: ${e.toString().split('\n').first}');
      return 0;
    }
  }

  static bool _hasBengali(String s) => s.codeUnits.any((c) => c >= 0x0980 && c <= 0x09FF);

  /// Sob line English letter e. Urdu (Arabic script) online e, baki offline e.
  static Future<Lyrics> _finish(Lyrics l) async {
    final plainLines = l.plain?.split('\n') ?? const <String>[];
    final arabic = <String>{
      for (final s in l.synced) if (hasArabicScript(s.text)) s.text,
      for (final p in plainLines) if (hasArabicScript(p)) p,
    }.take(140).toList();
    final map = <String, String>{};
    if (arabic.isNotEmpty) await _online(arabic, map);
    // Bangla lekha Bangla-i thakbe; baki sob bhasha (Hindi, Urdu ...) English letter e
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

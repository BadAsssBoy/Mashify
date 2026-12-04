import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/transliterate.dart';
import '../models/track.dart';

class LyricLine {
  const LyricLine(this.time, this.text);

  final Duration time;
  final String text;
}

class Lyrics {
  const Lyrics({this.synced = const [], this.plain});

  final List<LyricLine> synced;
  final String? plain;

  bool get hasSynced => synced.isNotEmpty;
}

/// Lyrics LRCLIB (lrclib.net) theke — free, synced (live) lyrics dey.
/// Beshirbhag English/Hindi gaan pawa jay, kichu Bangla gaan o.
class LyricsService {
  static final Map<String, Lyrics?> _cache = {};

  static final _bracket = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final _feat = RegExp(r'\b(feat|ft|featuring)\b\.?.*$', caseSensitive: false);
  static final _lrc = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');

  static Future<Lyrics?> fetch(Track t) async {
    if (_cache.containsKey(t.id)) return _cache[t.id];
    Lyrics? result;
    try {
      result = await _lookup(t);
    } catch (e) {
      debugPrint('[Sur] lyrics failed: $e');
      rethrow; // network error — cache korbo na, abar try kora jabe
    }
    _cache[t.id] = result;
    return result;
  }

  static String? _plain(String? s) => s == null ? null : s.split('\n').map(romanizeLine).join('\n');

  static String _clean(String s) =>
      s.replaceAll(_bracket, ' ').replaceAll(_feat, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static Future<Lyrics?> _lookup(Track t) async {
    var title = _clean(t.cleanTitle);
    var artist = _clean(t.cleanArtist);
    // "Artist - Song" format
    final dash = title.split(RegExp(r'\s[-–|]\s'));
    if (dash.length >= 2) {
      artist = dash.first.trim();
      title = dash.sublist(1).join(' ').trim();
    }

    final queries = <String>{
      '$title $artist',
      title,
      // Bangla/Hindi script title hole English letter e o khuji
      if (hasIndicScript('$title $artist')) romanize('$title $artist'),
    }.where((q) => q.trim().isNotEmpty);

    final dur = t.duration?.inSeconds;
    for (final q in queries) {
      final list = await _search(q);
      Map<String, dynamic>? best;
      var bestDiff = 1 << 30;
      for (final r in list) {
        final synced = (r['syncedLyrics'] as String?)?.trim() ?? '';
        if (synced.isEmpty) continue;
        final d = (r['duration'] as num?)?.toInt();
        final diff = (dur == null || d == null) ? 0 : (d - dur).abs();
        if (diff < bestDiff) {
          best = r;
          bestDiff = diff;
        }
      }
      // duration onek alada hole onno gaan — skip
      if (best != null && bestDiff <= 12) {
        final lines = _parse(best['syncedLyrics'] as String);
        if (lines.isNotEmpty) return Lyrics(synced: lines, plain: _plain(best['plainLyrics'] as String?));
      }
    }
    // synced na pele plain lyrics
    final list = await _search('$title $artist');
    for (final r in list) {
      final plain = (r['plainLyrics'] as String?)?.trim() ?? '';
      final d = (r['duration'] as num?)?.toInt();
      final ok = dur == null || d == null || (d - dur).abs() <= 12;
      if (plain.isNotEmpty && ok) return Lyrics(plain: _plain(plain));
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>> _search(String q) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {'q': q});
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.userAgentHeader, 'Mashify/1.0 (personal player)');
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

  static List<LyricLine> _parse(String lrc) {
    final out = <LyricLine>[];
    for (final raw in lrc.split('\n')) {
      final matches = _lrc.allMatches(raw).toList();
      if (matches.isEmpty) continue;
      final text = romanizeLine(raw.substring(matches.last.end).trim());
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

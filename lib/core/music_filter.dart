import 'package:flutter/foundation.dart';

import '../models/track.dart';
import '../services/yt_service.dart';

/// Rules for what counts as a single released song (no compilations, videos or mixes).
class MusicFilter {
  static final _audioRe = RegExp(r'official audio|\(audio\)|\[audio\]|\baudio\b|lyric', caseSensitive: false);
  static final _videoishRe = RegExp(
      r'official video|music video|video song|full video|trailer|teaser|reaction|\blive\b|concert|making of|behind the scenes|interview|shorts|episode|podcast|jukebox|nonstop|mashup',
      caseSensitive: false);
  static final _compRe = RegExp(
      r'সেরা|বাছাই|জুকবক্স|নন ?স্টপ|best of|top \d+|\d+\s*(best|top)|non ?stop|jukebox|collection|all songs|hit songs|top songs|hits|songs\b|playlist|album|\bmix\b|mashup|\bvol\b|part \d+|\bepisode',
      caseSensitive: false);

  /// Alternate versions that are not the original release.
  static final _variantRe = RegExp(
      r'remix|dandiya|\bdj\b|slowed|reverb|sped up|speed up|\b8d\b|bass boost|karaoke|instrumental|\bcover\b|lo-?fi|nightcore|reprise|rework|\bflip\b',
      caseSensitive: false);

  /// Lowercase letters/digits only, for loose name comparison.
  static String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  static bool isOriginal(Track t) => !_variantRe.hasMatch(t.title);

  /// True when [artist] is the song's artist (or one of several credited artists).
  static bool artistMatches(Track t, String artist) {
    final want = norm(artist);
    if (want.isEmpty) return false;
    final parts = t.cleanArtist.split(RegExp(r',|&|/|\bfeat\.?\b|\bx\b', caseSensitive: false));
    for (final p in [t.cleanArtist, ...parts]) {
      final a = norm(p);
      if (a.isEmpty) continue;
      if (a.contains(want) || (a.length >= 4 && want.contains(a))) return true;
    }
    return false;
  }

  static bool isAudio(Track t) => t.author.endsWith('- Topic') || _audioRe.hasMatch(t.title);

  static bool isSingleSong(Track t) {
    if (_videoishRe.hasMatch(t.title) || _compRe.hasMatch(t.title)) return false;
    final m = t.duration?.inMinutes;
    return m == null || m <= 9;
  }

  /// Searches the music catalog and keeps only single songs.
  /// Android uses the YouTube Music "Songs" filter; iOS searches "official audio" and prefers audio uploads.
  static Future<SearchFeed> search(YtService yt, String query, {bool priority = false}) {
    final native = defaultTargetPlatform == TargetPlatform.android;
    return yt.feed(native ? query : '$query official audio', priority: priority, music: true);
  }

  static List<Track> clean(List<Track> items) {
    final native = defaultTargetPlatform == TargetPlatform.android;
    var all = items.where((t) => isSingleSong(t) && isOriginal(t)).toList();
    if (!native) {
      final strict = all.where(isAudio).toList();
      if (strict.length >= 4) all = strict;
    }
    return all;
  }
}

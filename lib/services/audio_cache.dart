import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_usage.dart';
import 'net_client.dart';
import 'yt_service.dart' show NpStream;

/// Audio on the device, like Spotify / YouTube Music:
///  - every song that is streamed from start to end is kept on disk, so playing it again is
///    instant and works offline (oldest copies are removed above [maxBytes]);
///  - the first 256 KiB of songs that are likely to be tapped next are kept in memory, so they
///    start without waiting for the first download.
class AudioCache {
  static const _limitKey = 'cache_limit_mb';

  /// Size limit of the song cache (the user can change it in settings).
  static int maxBytes = 300 * 1024 * 1024;
  static const headBytes = 256 * 1024;

  static Directory? _dir;
  static final Set<String> _writing = {};
  static final LinkedHashMap<String, _Head> _heads = LinkedHashMap();
  static final Set<String> _headBusy = {};

  static Future<Directory?> _root() async {
    if (_dir != null) return _dir;
    try {
      final base = await getTemporaryDirectory();
      final d = Directory('${base.path}/audio');
      if (!await d.exists()) await d.create(recursive: true);
      return _dir = d;
    } catch (_) {
      return null;
    }
  }

  static int get limitMb => maxBytes ~/ (1024 * 1024);

  static Future<void> load() async {
    try {
      final mb = (await SharedPreferences.getInstance()).getInt(_limitKey);
      if (mb != null && mb >= 50) maxBytes = mb * 1024 * 1024;
    } catch (_) {/* keep the default */}
  }

  static Future<void> setLimitMb(int mb) async {
    maxBytes = mb * 1024 * 1024;
    try {
      await (await SharedPreferences.getInstance()).setInt(_limitKey, mb);
    } catch (_) {}
    unawaited(trim());
  }

  /// Bytes used by saved songs in the cache.
  static Future<int> usedBytes() async {
    var total = 0;
    try {
      final d = await _root();
      if (d == null) return 0;
      await for (final e in d.list()) {
        if (e is File && !e.path.endsWith('.part')) total += await e.length();
      }
    } catch (_) {/* best effort */}
    return total;
  }

  /// Deletes every cached song (a song that is being saved right now is left alone).
  static Future<void> clear() async {
    _heads.clear();
    try {
      final d = await _root();
      if (d == null) return;
      await for (final e in d.list()) {
        if (e is! File) continue;
        if (e.path.endsWith('.part') && _writing.any((id) => e.path.contains('/$id.'))) continue;
        try {
          await e.delete();
        } catch (_) {}
      }
    } catch (_) {/* best effort */}
  }

  static String extFor(String mime) => mime.contains('webm') ? 'webm' : 'm4a';

  /// The fully downloaded copy of a song, or null.
  static Future<File?> file(String id) async {
    final d = await _root();
    if (d == null) return null;
    for (final e in const ['webm', 'm4a']) {
      final f = File('${d.path}/$id.$e');
      try {
        if (await f.exists() && await f.length() > 0) {
          // used recently: moves to the back of the removal order
          unawaited(f.setLastModified(DateTime.now()).then<void>((_) {}, onError: (_) {}));
          return f;
        }
      } catch (_) {/* treat as missing */}
    }
    return null;
  }

  /// Starts saving a song that is being streamed from byte 0 to the end.
  /// Null when it is already being saved or already on disk.
  static Future<CacheWriter?> begin(String id, String mime, int length) async {
    if (!_writing.add(id)) return null;
    try {
      final d = await _root();
      if (d == null) {
        _writing.remove(id);
        return null;
      }
      final ext = extFor(mime);
      final done = File('${d.path}/$id.$ext');
      if (await done.exists()) {
        _writing.remove(id);
        return null;
      }
      final part = File('${d.path}/$id.$ext.part');
      final sink = part.openWrite();
      unawaited(sink.done.then<void>((_) {}, onError: (_) {}));
      return CacheWriter._(id, part, done, sink, length);
    } catch (_) {
      _writing.remove(id);
      return null;
    }
  }

  /// Removes the oldest copies above the size limit, and leftovers of interrupted downloads.
  static Future<void> trim() async {
    try {
      final d = await _root();
      if (d == null) return;
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is! File) continue;
        if (e.path.endsWith('.part')) {
          if (!_writing.any((id) => e.path.contains('/$id.'))) {
            try {
              await e.delete();
            } catch (_) {}
          }
          continue;
        }
        final st = await e.stat();
        total += st.size;
        files.add((e, st.size, st.modified));
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      for (final f in files) {
        if (total <= maxBytes * 0.9) break;
        try {
          await f.$1.delete();
          total -= f.$2;
        } catch (_) {}
      }
    } catch (_) {/* best effort */}
  }

  /// The prepared first bytes of a song, if they match this exact stream.
  static Uint8List? head(String id, NpStream s) {
    final h = _heads[id];
    return (h != null && h.mime == s.mime && h.bitrate == s.bitrate) ? h.bytes : null;
  }

  /// Downloads the first 256 KiB of a stream in advance (best effort, silent on failure).
  static Future<void> prefetchHead(String id, NpStream s) async {
    if (_heads.containsKey(id) || !_headBusy.add(id)) return;
    try {
      if (await file(id) != null) return; // the whole song is already on disk
      final res = await Net.get(s.url, s.headers, range: 'bytes=0-${headBytes - 1}', timeout: const Duration(seconds: 10));
      if (res.status != 206 && res.status != 200) {
        await res.body.drain<void>();
        return;
      }
      final b = BytesBuilder(copy: false);
      await for (final c in res.body.timeout(const Duration(seconds: 12))) {
        b.add(c);
        if (b.length >= headBytes) break;
      }
      var data = b.takeBytes();
      DataUsage.I.add(data.length);
      if (data.length > headBytes) data = Uint8List.sublistView(data, 0, headBytes);
      if (data.isEmpty) return;
      _heads[id] = _Head(data, s.mime, s.bitrate);
      while (_heads.length > 12) {
        _heads.remove(_heads.keys.first);
      }
    } catch (_) {/* best effort */} finally {
      _headBusy.remove(id);
    }
  }
}

class _Head {
  _Head(this.bytes, this.mime, this.bitrate);

  final Uint8List bytes;
  final String mime;
  final int bitrate;
}

/// Writes one song to disk while it streams. The file only gets its final name when every byte arrived.
class CacheWriter {
  CacheWriter._(this._id, this._part, this._done, this._sink, this._length);

  final String _id;
  final File _part;
  final File _done;
  final IOSink _sink;
  final int _length;
  int _n = 0;
  bool _broken = false;

  void add(List<int> data) {
    if (_broken) return;
    try {
      _sink.add(data);
      _n += data.length;
    } catch (_) {
      _broken = true;
    }
  }

  Future<void> finish({required bool complete}) async {
    try {
      await _sink.flush();
      await _sink.close();
      if (complete && !_broken && _n == _length && _n > 0) {
        await _part.rename(_done.path);
        unawaited(AudioCache.trim());
      } else {
        await _part.delete();
      }
    } catch (_) {
      try {
        await _part.delete();
      } catch (_) {}
    } finally {
      AudioCache._writing.remove(_id);
    }
  }
}

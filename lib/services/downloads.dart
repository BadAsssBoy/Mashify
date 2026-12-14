import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'abr.dart';
import 'audio_cache.dart';
import 'chunked_source.dart';
import 'net_state.dart';
import 'yt_service.dart';

enum DownloadStatus { none, queued, downloading, done, failed }

class DownloadItem {
  DownloadItem(this.track, this.file, this.bytes, this.at);

  final Track track;

  /// File name inside the downloads folder.
  final String file;
  final int bytes;
  final int at;

  Map<String, dynamic> toJson() => {'t': track.toJson(), 'f': file, 'b': bytes, 'a': at};

  factory DownloadItem.fromJson(Map<String, dynamic> j) => DownloadItem(
        Track.fromJson(Map<String, dynamic>.from(j['t'] as Map)),
        j['f'] as String,
        (j['b'] as num).toInt(),
        (j['a'] as num).toInt(),
      );
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// Songs saved on the phone on purpose (unlike [AudioCache], which is automatic and can be trimmed).
/// They play without internet and are never removed unless the user removes them.
class Downloads extends ChangeNotifier {
  Downloads._();

  static final Downloads I = Downloads._();

  static const _prefKey = 'mashify_downloads_v1';
  static const _wifiKey = 'downloads_wifi_only';

  final Map<String, DownloadItem> _items = {};
  final List<Track> _queue = [];
  final Set<String> _failed = {};

  /// 0..1 of the song that is downloading now. Separate from the list state, so a progress tick
  /// doesn't rebuild every song tile.
  final ValueNotifier<double> progress = ValueNotifier(0);

  YtService? _yt;
  Directory? _dir;
  bool _inited = false;
  bool _running = false;
  String? _active;
  String? _cancelId;
  String? _waiting;

  /// Download only on unmetered Wi-Fi.
  bool wifiOnly = true;

  bool get supported => Platform.isAndroid;
  String? get waiting => _waiting;
  String? get activeId => _active;
  int get queuedCount => _queue.length;
  int get count => _items.length;
  int get totalBytes => _items.values.fold(0, (a, b) => a + b.bytes);

  /// Newest download first.
  List<Track> get tracks {
    final l = _items.values.toList()..sort((a, b) => b.at.compareTo(a.at));
    return [for (final i in l) i.track];
  }

  bool has(String id) => _items.containsKey(id);

  DownloadStatus statusOf(String id) {
    if (_items.containsKey(id)) return DownloadStatus.done;
    if (_active == id) return DownloadStatus.downloading;
    if (_queue.any((t) => t.id == id)) return DownloadStatus.queued;
    if (_failed.contains(id)) return DownloadStatus.failed;
    return DownloadStatus.none;
  }

  static String fmt(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(b >= 100 * (1 << 20) ? 0 : 1)} MB';
    return '${(b / 1024).round()} KB';
  }

  Future<Directory?> _root() async {
    if (_dir != null) return _dir;
    try {
      final base = await getApplicationSupportDirectory();
      final d = Directory('${base.path}/downloads');
      if (!await d.exists()) await d.create(recursive: true);
      return _dir = d;
    } catch (_) {
      return null;
    }
  }

  Future<void> init(YtService yt) async {
    _yt = yt;
    if (_inited || !supported) return;
    _inited = true;
    try {
      final p = await SharedPreferences.getInstance();
      wifiOnly = p.getBool(_wifiKey) ?? true;
      final raw = p.getString(_prefKey);
      final dir = await _root();
      if (raw != null && dir != null) {
        for (final e in (jsonDecode(raw) as List)) {
          final it = DownloadItem.fromJson(Map<String, dynamic>.from(e as Map));
          if (await File('${dir.path}/${it.file}').exists()) _items[it.track.id] = it;
        }
      }
    } catch (e) {
      debugPrint('[Mashify] downloads load failed: $e');
    }
    // connection changed (Wi-Fi came back, ...): continue waiting downloads
    NetState.info.addListener(() {
      if (_queue.isNotEmpty) unawaited(_pump());
    });
    notifyListeners();
  }

  Future<void> setWifiOnly(bool v) async {
    wifiOnly = v;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setBool(_wifiKey, v);
    } catch (_) {}
    if (_queue.isNotEmpty) unawaited(_pump());
  }

  void _save() {
    SharedPreferences.getInstance()
        .then((p) => p.setString(_prefKey, jsonEncode([for (final i in _items.values) i.toJson()])))
        .then<void>((_) {}, onError: (_) {});
  }

  /// The saved file of a song, or null. A missing file is dropped from the list.
  Future<File?> fileOf(String id) async {
    final it = _items[id];
    if (it == null) return null;
    final dir = await _root();
    if (dir == null) return null;
    final f = File('${dir.path}/${it.file}');
    if (await f.exists()) return f;
    _items.remove(id);
    _save();
    notifyListeners();
    return null;
  }

  // ---------- Queue ----------
  void enqueue(Track t) => enqueueAll([t]);

  void enqueueAll(Iterable<Track> list) {
    if (!supported) return;
    var added = false;
    for (final t in list) {
      if (_items.containsKey(t.id) || _queue.any((x) => x.id == t.id)) continue;
      _failed.remove(t.id);
      _queue.add(t);
      added = true;
    }
    if (!added) return;
    notifyListeners();
    unawaited(_pump());
  }

  void cancel(String id) {
    _queue.removeWhere((t) => t.id == id);
    _failed.remove(id);
    if (_active == id) _cancelId = id;
    notifyListeners();
  }

  Future<void> remove(String id) async {
    cancel(id);
    final it = _items.remove(id);
    if (it != null) {
      final dir = await _root();
      if (dir != null) {
        try {
          await File('${dir.path}/${it.file}').delete();
        } catch (_) {}
      }
      _save();
    }
    notifyListeners();
  }

  Future<void> removeAll() async {
    for (final id in _items.keys.toList()) {
      await remove(id);
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final why = !NetState.online
            ? 'Waiting for internet'
            : (wifiOnly && !NetState.onWifi ? 'Waiting for Wi-Fi' : null);
        if (why != null) {
          if (_waiting != why) {
            _waiting = why;
            notifyListeners();
          }
          break;
        }
        _waiting = null;
        final t = _queue.first;
        _active = t.id;
        _cancelId = null;
        progress.value = 0;
        notifyListeners();
        var retryLater = false;
        try {
          await _download(t);
        } on _Cancelled {
          // removed by the user
        } catch (e) {
          debugPrint('[Mashify] download ${t.id} failed: ${e.toString().split('\n').first}');
          if (!NetState.online) {
            retryLater = true; // stays in the queue and continues when the connection is back
          } else {
            _failed.add(t.id);
          }
        }
        _active = null;
        if (retryLater) {
          notifyListeners();
          break;
        }
        _queue.removeWhere((x) => x.id == t.id);
        notifyListeners();
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _download(Track t) async {
    final yt = _yt;
    final dir = await _root();
    if (yt == null || dir == null) throw StateError('downloads not ready');

    // Already in the automatic cache (played to the end before)? Copy it, no download needed.
    final cached = await AudioCache.file(t.id);
    if (cached != null) {
      final ext = cached.path.endsWith('.webm') ? 'webm' : 'm4a';
      final dest = File('${dir.path}/${t.id}.$ext');
      await cached.copy(dest.path);
      _finish(t, dest.uri.pathSegments.last, await dest.length());
      return;
    }

    final streams = await yt.newPipeStreams(t.id).timeout(const Duration(seconds: 40));
    final s = Abr.best(streams);
    if (s == null) throw StateError('no audio streams');
    final src = ChunkedHttpSource(
      url: s.url,
      headers: s.headers,
      mime: s.mime,
      refresh: () async {
        final fresh = await yt.newPipeStreams(t.id, force: true);
        for (final f in fresh) {
          if (f.mime == s.mime && f.bitrate == s.bitrate) return (url: f.url, headers: f.headers);
        }
        return null;
      },
    );
    final res = await src.request();
    final total = res.sourceLength ?? res.contentLength ?? 0;
    final name = '${t.id}.${AudioCache.extFor(s.mime)}';
    final part = File('${dir.path}/$name.part');
    final sink = part.openWrite();
    var got = 0;
    try {
      await for (final c in res.stream) {
        if (_cancelId == t.id) throw const _Cancelled();
        sink.add(c);
        got += c.length;
        if (total > 0) progress.value = (got / total).clamp(0.0, 1.0).toDouble();
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        await part.delete();
      } catch (_) {}
      rethrow;
    }
    if (total > 0 && got < total) {
      try {
        await part.delete();
      } catch (_) {}
      throw const HttpException('incomplete download');
    }
    await part.rename('${dir.path}/$name');
    _finish(t, name, got);
    debugPrint('[Mashify] downloaded ${t.id} (${fmt(got)}, ${(s.bitrate / 1000).round()} kbps)');
  }

  void _finish(Track t, String file, int bytes) {
    _items[t.id] = DownloadItem(t, file, bytes, DateTime.now().millisecondsSinceEpoch);
    _failed.remove(t.id);
    _save();
    // artwork too, so lists and Now Playing look right offline
    for (final u in [t.thumb, t.artFallback]) {
      DefaultCacheManager().downloadFile(u).then<void>((_) {}, onError: (_) {});
    }
  }
}

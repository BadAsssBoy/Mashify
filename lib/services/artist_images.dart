import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'power_policy.dart';

/// Official artist photos from the YouTube Music "Artists" search (Android, via NewPipe).
/// Found photos are saved on the device, so each artist is looked up only once.
/// Without a photo (iOS, or no match) the UI shows initials.
class ArtistImages {
  static const _channel = MethodChannel('sur/newpipe');
  static const _prefKey = 'artist_img_v2';
  static final Map<String, String> _urls = {};
  static final Set<String> _missing = {};
  static final Map<String, Future<String?>> _inflight = {};
  static Future<void>? _loaded;

  static Future<void> _load() => _loaded ??= () async {
        try {
          final p = await SharedPreferences.getInstance();
          final raw = p.getString(_prefKey);
          if (raw != null) {
            (jsonDecode(raw) as Map).forEach((k, v) => _urls[k.toString()] = v.toString());
          }
        } catch (_) {/* start with an empty cache */}
      }();

  /// Photo URL if it is already known (no network).
  static String? cached(String name) => _urls[name];

  static Future<String?> of(String name) async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    await _load();
    final hit = _urls[name];
    if (hit != null) return hit;
    if (_missing.contains(name)) return null;
    return _inflight[name] ??= _fetch(name).whenComplete(() => _inflight.remove(name));
  }

  /// Loads the photos for all [names] in the background, 4 at a time, so they are ready
  /// before the Search tab is opened. Already known artists are skipped.
  static Future<void> warm(List<String> names) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await PowerPolicy.refresh();
    if (!PowerPolicy.bulkOk) return;
    await _load();
    final todo = [for (final n in names) if (!_urls.containsKey(n) && !_missing.contains(n)) n];
    for (var i = 0; i < todo.length; i += 4) {
      await Future.wait([for (final n in todo.skip(i).take(4)) of(n)]);
    }
  }

  static Future<String?> _fetch(String name) async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('artistPhoto', {'name': name});
      final url = r?['url'] as String?;
      if (url == null || url.isEmpty) {
        _missing.add(name);
        debugPrint('[Mashify] artist photo: none for "$name"');
        return null;
      }
      _urls[name] = url;
      unawaited(SharedPreferences.getInstance()
          .then((p) => p.setString(_prefKey, jsonEncode(_urls)))
          .then<void>((_) {}, onError: (_) {}));
      debugPrint('[Mashify] artist photo "$name" -> ${r?['name']}');
      return url;
    } catch (e) {
      debugPrint('[Mashify] artist photo "$name" failed: ${e.toString().split('\n').first}');
      return null;
    }
  }
}

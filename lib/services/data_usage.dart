import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'net_state.dart';

/// How much data the app has downloaded for music, split by Wi-Fi and mobile data.
/// Counts streaming, prefetching and downloads. Songs played from the cache or from downloads use none.
class DataUsage extends ChangeNotifier {
  DataUsage._();

  static final DataUsage I = DataUsage._();
  static const _key = 'data_usage_v1';

  int wifiBytes = 0;
  int mobileBytes = 0;
  DateTime since = DateTime.now();

  Timer? _saveTimer;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> init() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      wifiBytes = (m['wifi'] as num?)?.toInt() ?? 0;
      mobileBytes = (m['mobile'] as num?)?.toInt() ?? 0;
      final s = (m['since'] as num?)?.toInt();
      if (s != null) since = DateTime.fromMillisecondsSinceEpoch(s);
    } catch (e) {
      debugPrint('[Mashify] data usage load failed: $e');
    }
  }

  /// Called for every chunk that arrives from the network.
  void add(int bytes) {
    if (bytes <= 0) return;
    if (NetState.onWifi) {
      wifiBytes += bytes;
    } else {
      mobileBytes += bytes;
    }
    _saveTimer ??= Timer(const Duration(seconds: 15), _save);
    final now = DateTime.now();
    if (now.difference(_lastNotify).inMilliseconds > 1000) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  Future<void> reset() async {
    wifiBytes = 0;
    mobileBytes = 0;
    since = DateTime.now();
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _key,
        jsonEncode({'wifi': wifiBytes, 'mobile': mobileBytes, 'since': since.millisecondsSinceEpoch}),
      );
    } catch (_) {/* the counter is only informational */}
  }
}

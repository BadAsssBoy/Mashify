import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'net_state.dart';

/// Streaming quality choice.
/// auto = adapts to the connection (default), high = always the best, normal = about 128 kbps,
/// saver = about 70 kbps (uses roughly half the data).
enum QualityMode { auto, high, normal, saver }

/// Other playback switches.
class PlaybackPrefs {
  static const _gaplessKey = 'gapless';

  static const _stableKey = 'stable_volume';
  static const _fadeKey = 'fade_secs';

  /// No pause between songs (the next one is prepared behind the current one).
  static bool gapless = true;

  /// Evens out loud and quiet songs (Android audio effect).
  static bool stableVolume = false;

  /// Seconds the old song fades out and the next fades in (0 = off).
  static int fadeSecs = 0;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      gapless = p.getBool(_gaplessKey) ?? true;
      stableVolume = p.getBool(_stableKey) ?? false;
      fadeSecs = p.getInt(_fadeKey) ?? 0;
    } catch (e) {
      debugPrint('[Mashify] playback prefs load failed: $e');
    }
  }

  static Future<void> setStableVolume(bool v) async {
    stableVolume = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_stableKey, v);
    } catch (_) {}
  }

  static Future<void> setFadeSecs(int v) async {
    fadeSecs = v;
    try {
      await (await SharedPreferences.getInstance()).setInt(_fadeKey, v);
    } catch (_) {}
  }

  static Future<void> setGapless(bool v) async {
    gapless = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_gaplessKey, v);
    } catch (_) {}
  }
}

/// Separate choice for Wi-Fi and for mobile data, like Spotify / YouTube Music.
class Quality {
  static const _wifiKey = 'quality_wifi';
  static const _mobileKey = 'quality_mobile';

  static QualityMode wifi = QualityMode.auto;
  static QualityMode mobile = QualityMode.auto;

  /// The choice that applies on the current connection.
  static QualityMode get active => NetState.onWifi ? wifi : mobile;

  /// Highest bitrate in kbps that a mode allows (null = no limit).
  static double? capKbps(QualityMode m) => switch (m) {
        QualityMode.saver => 72,
        QualityMode.normal => 130,
        _ => null,
      };

  static String label(QualityMode m) => switch (m) {
        QualityMode.auto => 'Auto',
        QualityMode.high => 'High',
        QualityMode.normal => 'Normal',
        QualityMode.saver => 'Data saver',
      };

  static String hint(QualityMode m) => switch (m) {
        QualityMode.auto => 'Best quality the connection can carry',
        QualityMode.high => 'Always the highest quality',
        QualityMode.normal => 'About 128 kbps',
        QualityMode.saver => 'About 70 kbps, uses less data',
      };

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      wifi = _read(p.getString(_wifiKey));
      mobile = _read(p.getString(_mobileKey));
    } catch (e) {
      debugPrint('[Mashify] quality load failed: $e');
    }
  }

  static QualityMode _read(String? v) {
    for (final m in QualityMode.values) {
      if (m.name == v) return m;
    }
    return QualityMode.auto;
  }

  static Future<void> set({required bool forWifi, required QualityMode mode}) async {
    if (forWifi) {
      wifi = mode;
    } else {
      mobile = mode;
    }
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(forWifi ? _wifiKey : _mobileKey, mode.name);
    } catch (_) {/* the choice still applies for this session */}
  }
}

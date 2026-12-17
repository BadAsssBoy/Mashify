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
  static const _prefetchKey = 'prefetch_mobile';
  static const _keepNotifKey = 'keep_notification';
  static const _updateKey = 'update_check';

  /// No pause between songs (the next one is prepared behind the current one).
  static bool gapless = true;

  /// Evens out loud and quiet songs (Android audio effect).
  static bool stableVolume = false;

  /// Load the next song's start in advance on mobile data too (off saves a little data).
  static bool prefetchMobile = true;

  /// Keep the player notification (and the service) after pausing. Applies at the next app start.
  static bool keepNotification = true;

  /// Look for a new version when the app opens.
  static bool updateCheck = true;

  /// Seconds the old song fades out and the next fades in (0 = off).
  static int fadeSecs = 0;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      gapless = p.getBool(_gaplessKey) ?? true;
      stableVolume = p.getBool(_stableKey) ?? false;
      fadeSecs = p.getInt(_fadeKey) ?? 0;
      prefetchMobile = p.getBool(_prefetchKey) ?? true;
      keepNotification = p.getBool(_keepNotifKey) ?? true;
      updateCheck = p.getBool(_updateKey) ?? true;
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

  static Future<void> setKeepNotification(bool v) async {
    keepNotification = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_keepNotifKey, v);
    } catch (_) {}
  }

  static Future<void> setUpdateCheck(bool v) async {
    updateCheck = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_updateKey, v);
    } catch (_) {}
  }

  static Future<void> setPrefetchMobile(bool v) async {
    prefetchMobile = v;
    try {
      await (await SharedPreferences.getInstance()).setBool(_prefetchKey, v);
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

  /// Rough data use, so the choice is easy to judge.
  static String perHour(QualityMode m) => switch (m) {
        QualityMode.auto => 'up to ~70 MB / hour',
        QualityMode.high => '~70 MB / hour',
        QualityMode.normal => '~55 MB / hour',
        QualityMode.saver => '~30 MB / hour',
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

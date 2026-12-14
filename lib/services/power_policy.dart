import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reads the battery state (Android) so background work can back off when it matters,
/// the way Spotify / YouTube Music do: no bulk preloading in Battery Saver or when the battery is low.
class PowerPolicy {
  static const _ch = MethodChannel('sur/newpipe');
  static DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _saver = false, _charging = false;
  static int _level = 100;

  /// Re-reads the state at most once a minute. Keeps the last known values if it fails.
  static Future<void> refresh() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (DateTime.now().difference(_at) < const Duration(seconds: 60)) return;
    _at = DateTime.now();
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('powerState');
      if (r == null) return;
      _saver = r['saver'] == true;
      _charging = r['charging'] == true;
      _level = (r['level'] as num?)?.toInt() ?? 100;
    } catch (_) {/* keep the last known values */}
  }

  /// Battery Saver on, or battery almost empty and not charging: only do what the user asked for.
  static bool get lowPower => _saver || (!_charging && _level <= 15);

  /// Enough power for bulk background loading (all sections, artist photos).
  static bool get bulkOk => !_saver && (_charging || _level >= 30);
}

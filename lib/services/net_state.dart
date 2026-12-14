import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef NetInfo = ({bool online, bool wifi, bool metered});

/// Connection state from Android: online / offline, Wi-Fi or mobile data, metered or not.
/// Changes arrive instantly from the system (no polling).
class NetState {
  static const _ch = MethodChannel('sur/net');

  /// Notifies only when something actually changed.
  static final ValueNotifier<NetInfo> info =
      ValueNotifier<NetInfo>((online: true, wifi: true, metered: false));

  static bool _inited = false;
  static Timer? _debounce;

  static bool get online => info.value.online;

  /// Unmetered Wi-Fi / ethernet. A phone hotspot is Wi-Fi but metered, so it counts as mobile data.
  static bool get onWifi => info.value.wifi && !info.value.metered;

  static Future<void> init() async {
    if (_inited || !Platform.isAndroid) return;
    _inited = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        // the system sends several events for one change: wait a moment, then read the final state
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 500), _refresh);
      }
    });
    await _refresh();
  }

  static Future<void> _refresh() async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('get');
      if (m == null) return;
      final next = (online: m['online'] == true, wifi: m['wifi'] == true, metered: m['metered'] == true);
      if (next == info.value) return;
      final was = info.value;
      info.value = next;
      debugPrint('[Mashify] net: ${next.online ? (next.wifi && !next.metered ? "wifi" : "mobile data") : "offline"}'
          '${was.online != next.online ? " (changed)" : ""}');
    } catch (e) {
      debugPrint('[Mashify] net state failed: $e');
    }
  }
}

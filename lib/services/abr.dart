import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'power_policy.dart';
import 'quality.dart';
import 'yt_service.dart' show NpStream;

/// Measured download speed, smoothed over the last chunks (kilobits per second).
class NetSpeed {
  static const _prefKey = 'abr_kbps';
  static double? _kbps;
  static DateTime _saved = DateTime.fromMillisecondsSinceEpoch(0);

  /// null until the first measurement (or a saved one from the last session).
  static double? get kbps => _kbps;

  static Future<void> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getDouble(_prefKey);
      if (v != null && _kbps == null) _kbps = v;
    } catch (_) {/* start without an estimate */}
  }

  /// One finished download: [bytes] in [ms] milliseconds.
  static void add(int bytes, int ms) {
    if (ms <= 0 || bytes <= 0) return;
    final s = bytes * 8 / ms; // kbit/s
    final old = _kbps;
    _kbps = old == null ? s : old * 0.5 + s * 0.5;
    // saved at most once a minute, so the next launch starts with a good estimate
    if (DateTime.now().difference(_saved) > const Duration(minutes: 1)) {
      _saved = DateTime.now();
      SharedPreferences.getInstance()
          .then((p) => p.setDouble(_prefKey, _kbps!))
          .then<void>((_) {}, onError: (_) {});
    }
  }
}

/// Adaptive bitrate: picks the audio quality (e.g. 48 / 128 / 160 kbps) that the connection can
/// carry with plenty of headroom, steps down when playback stalls and back up when it runs smoothly.
class Abr {
  /// Description of the stream chosen last, e.g. "Opus 160 kbps" (shown in settings).
  static final ValueNotifier<String?> current = ValueNotifier<String?>(null);

  /// At or above this speed (kbit/s) the best quality is always used.
  static const goodKbps = 1500;

  /// Rungs to step down after stalls (0 = no penalty). Recovers one rung per smooth song.
  static int _penalty = 0;

  /// Playback stalled / ran dry: use a lower quality from now on.
  static void onStall() {
    if (_penalty < 3) _penalty++;
    debugPrint('[Mashify] abr: stall, stepping down (penalty $_penalty)');
  }

  /// A whole song played without trouble: step back up one rung.
  static void onGood() {
    if (_penalty > 0) {
      _penalty--;
      debugPrint('[Mashify] abr: smooth, stepping up (penalty $_penalty)');
    }
  }

  /// Opus (webm) sounds as good as AAC at roughly 70% of the bitrate, so it gives better quality per
  /// byte. This is why YouTube Music streams Opus by default.
  static bool _isOpus(NpStream s) => s.mime.contains('webm') || s.mime.contains('opus');

  /// Perceived quality: bitrate weighted by codec efficiency.
  static double _score(NpStream s) => s.bitrate / 1000 * (_isOpus(s) ? 1.4 : 1.0);

  static String _label(NpStream s) => '${_isOpus(s) ? 'opus' : 'aac'} ${(s.bitrate / 1000).round()}';

  /// The stream to save for offline use: the best quality the user's setting allows
  /// (the connection speed doesn't matter, the file is downloaded once).
  static NpStream? best(List<NpStream> streams) {
    if (streams.isEmpty) return null;
    final mc = Quality.capKbps(Quality.active);
    final ok = streams.where((s) => mc == null || s.bitrate / 1000 <= mc).toList();
    final pool = ok.isEmpty ? streams : ok;
    return pool.reduce((a, b) => _score(a) >= _score(b) ? a : b);
  }

  /// Returns [streams] ordered by preference: the chosen stream first, then the next lower ones
  /// (nearest first, as fallbacks that are safer to stream), then the higher ones.
  /// Quality is compared per codec (Opus counts for more at the same bitrate); the connection check
  /// uses the real bitrate, because that is what has to be downloaded.
  static List<NpStream> order(List<NpStream> streams, {bool log = false}) {
    if (streams.length < 2) return streams;
    final ladder = [...streams]..sort((a, b) => _score(b).compareTo(_score(a)));
    var cap = double.infinity; // highest bitrate (kbps) we are willing to download
    final sp = NetSpeed.kbps;
    // Like YouTube Music: a good connection always gets the best quality. Only a slow one is limited,
    // and then the connection must carry the bitrate twice over.
    final mode = Quality.active;
    if (mode != QualityMode.high && sp != null && sp < goodKbps) cap = sp / 2.0;
    // The user's choice (Normal / Data saver) is a hard limit on top of that
    final modeCap = Quality.capKbps(mode);
    if (modeCap != null) cap = math.min(cap, modeCap);
    var idx = ladder.indexWhere((s) => s.bitrate / 1000 <= cap);
    if (idx < 0) idx = ladder.length - 1;
    idx = math.min(idx + _penalty, ladder.length - 1);
    // Battery Saver: AAC is decoded by dedicated hardware on most phones, Opus by the CPU.
    // Take a decent AAC (96 kbps or more) at or below the chosen quality when there is one.
    if (mode != QualityMode.high && PowerPolicy.lowPower && _isOpus(ladder[idx])) {
      final aac = ladder.indexWhere((s) => !_isOpus(s) && s.bitrate / 1000 >= 96 && s.bitrate / 1000 <= cap);
      if (aac >= 0 && aac >= idx) idx = aac;
    }
    final out = [ladder[idx], ...ladder.sublist(idx + 1), ...ladder.sublist(0, idx).reversed];
    if (log) {
      final pick = ladder[idx];
      current.value = '${_isOpus(pick) ? 'Opus' : 'AAC'} ${(pick.bitrate / 1000).round()} kbps';
      debugPrint('[Mashify] abr: ${_label(ladder[idx])} kbps '
          '(mode ${mode.name}, speed ${sp?.round() ?? '?'} kbps, penalty $_penalty, '
          'options ${ladder.map(_label).join(' / ')})');
    }
    return out;
  }
}

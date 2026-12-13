import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';

/// A looping 0..1 value that only notifies [fps] times per second.
///
/// Decorative animations (spinning borders, drifting lights) look the same at 20-30 fps as at the
/// display's 120 Hz, but repainting them every vsync costs several times more GPU work and battery.
/// The ticker comes from the owning State, so it stops automatically when the screen is hidden
/// ([TickerMode]) or the app goes to the background.
class ThrottledSpin extends ValueNotifier<double> {
  ThrottledSpin(TickerProvider vsync, {required Duration period, int fps = 30})
      : _periodUs = period.inMicroseconds,
        _gapUs = 1000000 ~/ fps,
        super(0) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  final int _periodUs;
  final int _gapUs;
  late final Ticker _ticker;
  int _lastUs = -1 << 40;

  void _tick(Duration elapsed) {
    final us = elapsed.inMicroseconds;
    if (us - _lastUs < _gapUs) return;
    _lastUs = us;
    value = (us % _periodUs) / _periodUs;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

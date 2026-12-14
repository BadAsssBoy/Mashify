import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../services/lyrics_service.dart';
import '../services/net_state.dart';
import 'track_menu.dart' show toast;

/// Live (synced) lyrics: the line highlights as the song plays, and tapping jumps to that spot.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.track, required this.player});

  final Track track;
  final AudioPlayer player;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

enum _Status { loading, ready, notFound, error }

class _LyricsViewState extends State<LyricsView> {
  _Status _status = _Status.loading;
  Lyrics? _lyrics;
  List<GlobalKey> _keys = [];
  int _active = -1;
  DateTime _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _load = 0;
  int _shiftMs = 0; // per-song sync adjustment
  late Stream<Duration> _pos;
  Timer? _retry;
  int _autoTries = 0;

  @override
  void initState() {
    super.initState();
    NetState.info.addListener(_onNet);
    _pos = widget.player.createPositionStream(
        minPeriod: const Duration(milliseconds: 60), maxPeriod: const Duration(milliseconds: 120));
    _fetch();
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.track.id != widget.track.id) {
      _autoTries = 0;
      _fetch();
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    NetState.info.removeListener(_onNet);
    super.dispose();
  }

  /// The connection came back: try the lyrics again right away.
  void _onNet() {
    if (NetState.online && _status == _Status.error) {
      _autoTries = 0;
      _fetch();
    }
  }

  Future<void> _fetch() async {
    final id = ++_load;
    setState(() {
      _status = _Status.loading;
      _lyrics = null;
      _active = -1;
    });
    try {
      final l = await LyricsService.fetch(widget.track);
      final shift = await LyricsService.offsetFor(widget.track.id);
      if (!mounted || id != _load) return;
      setState(() {
        _shiftMs = shift != 0 ? shift : (l?.offsetMs ?? 0);
        _lyrics = l;
        _keys = [for (var i = 0; i < (l?.synced.length ?? 0); i++) GlobalKey()];
        _status = l == null ? _Status.notFound : _Status.ready;
      });
    } catch (_) {
      if (!mounted || id != _load) return;
      setState(() => _status = _Status.error);
      // Try again by itself a few times (4s, 8s, 12s) before leaving the Retry button
      _retry?.cancel();
      if (_autoTries < 3) {
        _autoTries++;
        _retry = Timer(Duration(seconds: 4 * _autoTries), () {
          if (mounted && id == _load && _status == _Status.error) _fetch();
        });
      }
    }
  }

  void _syncTo(int i, List<LyricLine> lines) {
    final pos = widget.player.position;
    final shift = (pos.inMilliseconds + 300 - lines[i].time.inMilliseconds).clamp(-90000, 90000);
    setState(() {
      _shiftMs = shift;
      _active = -1;
    });
    LyricsService.setOffset(widget.track.id, shift);
    HapticFeedback.mediumImpact();
    toast(ScaffoldMessenger.of(context), 'Lyrics synced for this song');
  }

  void _follow(Duration pos, List<LyricLine> lines) {
    var idx = -1;
    final p = pos - Duration(milliseconds: _shiftMs) + const Duration(milliseconds: 300);
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].time <= p) {
        idx = i;
      } else {
        break;
      }
    }
    if (idx == _active) return;
    _active = idx;
    if (idx < 0) return;
    // if the user scrolls manually, auto-scroll pauses for a while
    if (DateTime.now().difference(_userScrolledAt) < const Duration(seconds: 4)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = idx < _keys.length ? _keys[idx].currentContext : null;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(ctx,
            alignment: 0.35, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget message(IconData icon, String text, {VoidCallback? retry}) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 44, color: Colors.white.withValues(alpha: 0.6)),
              const SizedBox(height: 12),
              Text(text,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
              if (retry != null) ...[
                const SizedBox(height: 12),
                TextButton(onPressed: retry, child: const Text('Retry')),
              ],
            ]),
          ),
        );

    switch (_status) {
      case _Status.loading:
        return const Center(child: CircularProgressIndicator.adaptive());
      case _Status.notFound:
        return message(Icons.lyrics_outlined, 'No lyrics found for this song');
      case _Status.error:
        return message(Icons.wifi_off_rounded, 'Couldn\'t load lyrics', retry: () {
          _autoTries = 0;
          _fetch();
        });
      case _Status.ready:
        break;
    }

    final l = _lyrics!;
    if (!l.hasSynced) {
      // plain lyrics only
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(l.plain ?? '',
            style: const TextStyle(fontSize: 20, height: 1.5, fontWeight: FontWeight.w600)),
      );
    }

    final lines = l.synced;
    final view = NotificationListener<ScrollStartNotification>(
      onNotification: (n) {
        if (n.dragDetails != null) _userScrolledAt = DateTime.now();
        return false;
      },
      child: StreamBuilder<Duration>(
        stream: _pos,
        builder: (context, snap) {
          _follow(snap.data ?? Duration.zero, lines);
          return ShaderMask(
            // fade at the top and bottom
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
              stops: [0, 0.08, 0.92, 1],
            ).createShader(r),
            blendMode: BlendMode.dstIn,
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(vertical: MediaQuery.sizeOf(context).height * 0.12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < lines.length; i++)
                    GestureDetector(
                      key: _keys[i],
                      behavior: HitTestBehavior.opaque,
                      // Hold a line = "this line is being sung right now": the sync for this song is saved
                      onLongPress: () => _syncTo(i, lines),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.player.seek(lines[i].time + Duration(milliseconds: _shiftMs));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          style: TextStyle(
                            fontSize: i == _active ? 27 : 24,
                            fontWeight: FontWeight.w800,
                            height: 1.25,
                            color: i == _active
                                ? Colors.white
                                : Colors.white.withValues(alpha: i < _active ? 0.35 : 0.45),
                          ),
                          child: Text(lines[i].text.isEmpty ? '♪' : lines[i].text),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );

    return view;
  }
}

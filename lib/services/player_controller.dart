import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';
import 'audio_handler.dart';
import 'library_controller.dart';
import 'yt_service.dart';

enum LoopKind { off, all, one }

/// Queue, playback, shuffle/repeat, sleep timer ar dynamic color — shob ek jaygay.
class PlayerController extends ChangeNotifier {
  PlayerController(this.yt, this.library) {
    _sub = player.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) next(auto: true);
    });
  }

  final YtService yt;
  final LibraryController library;

  /// Notification / control center (main.dart theke set hoy)
  MashifyHandler? handler;

  // Android e headers sorasori ExoPlayer e jabe (proxy chara)
  final AudioPlayer player = AudioPlayer(useProxyForRequestHeaders: false);

  /// Bajte thaka gaaner artwork theke banano color scheme
  final ValueNotifier<ColorScheme?> scheme = ValueNotifier(null);

  late final StreamSubscription<ProcessingState> _sub;
  List<Track> _queue = [];
  List<Track> _original = []; // shuffle off korle ei order e ferot
  int _index = -1;
  int _token = 0; // druto tap korle purono request bad dite
  bool _resolving = false;
  bool _shuffle = false;
  LoopKind _repeat = LoopKind.off;
  double _speed = 1.0;
  String? _error;

  Timer? _sleepTimer;
  DateTime? _sleepAt;
  bool _sleepAtEnd = false;

  List<Track> get queue => List.unmodifiable(_queue);
  int get index => _index;
  Track? get current => (_index >= 0 && _index < _queue.length) ? _queue[_index] : null;
  bool get isResolving => _resolving;
  bool get shuffle => _shuffle;
  LoopKind get repeat => _repeat;
  double get speed => _speed;
  bool get hasNext => _index + 1 < _queue.length || (_repeat == LoopKind.all && _queue.isNotEmpty);
  String? get error => _error;

  bool get sleepActive => _sleepAt != null || _sleepAtEnd;

  String? get sleepLabel {
    if (_sleepAtEnd) return 'End of track';
    final at = _sleepAt;
    if (at == null) return null;
    final m = (at.difference(DateTime.now()).inSeconds / 60).ceil().clamp(1, 999);
    return '$m min left';
  }

  // ---------- Queue ----------
  Future<void> playFrom(List<Track> list, int i, {bool shuffled = false}) {
    if (list.isEmpty) return Future.value();
    _original = List.of(list);
    if (shuffled) _shuffle = true;
    if (_shuffle) {
      final pick = list[i];
      final rest = List.of(list)..removeAt(i);
      rest.shuffle(math.Random());
      _queue = [pick, ...rest];
      return _playAt(0);
    }
    _queue = List.of(list);
    return _playAt(i);
  }

  /// "Shuffle play" button — random gaan diye shuru
  Future<void> shufflePlay(List<Track> list) {
    if (list.isEmpty) return Future.value();
    return playFrom(list, math.Random().nextInt(list.length), shuffled: true);
  }

  Future<void> jumpTo(int i) => _playAt(i);

  void playNext(Track t) {
    if (_queue.isEmpty) {
      playFrom([t], 0);
      return;
    }
    _queue.insert(_index + 1, t);
    final cur = current;
    final oi = cur == null ? -1 : _original.indexWhere((x) => x.id == cur.id);
    _original.insert(oi < 0 ? _original.length : oi + 1, t);
    notifyListeners();
  }

  void addToQueue(Track t) {
    if (_queue.isEmpty) {
      playFrom([t], 0);
      return;
    }
    _queue.add(t);
    _original.add(t);
    notifyListeners();
  }

  void removeAt(int i) {
    if (i < 0 || i >= _queue.length || i == _index) return;
    final t = _queue.removeAt(i);
    final oi = _original.indexWhere((x) => x.id == t.id);
    if (oi >= 0) _original.removeAt(oi);
    if (i < _index) _index--;
    notifyListeners();
  }

  /// ReorderableListView er (oldIndex, newIndex) semantic
  void reorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    if (oldIndex == newIndex) return;
    final item = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, item);
    if (oldIndex == _index) {
      _index = newIndex;
    } else if (oldIndex < _index && newIndex >= _index) {
      _index--;
    } else if (oldIndex > _index && newIndex <= _index) {
      _index++;
    }
    if (!_shuffle) _original = List.of(_queue);
    notifyListeners();
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    final cur = current;
    if (cur != null) {
      if (_shuffle) {
        _original = List.of(_queue);
        final rest = List.of(_queue)..removeAt(_index);
        rest.shuffle(math.Random());
        _queue = [cur, ...rest];
        _index = 0;
      } else {
        _queue = List.of(_original);
        final i = _queue.indexWhere((x) => x.id == cur.id);
        _index = i < 0 ? 0 : i;
      }
    }
    notifyListeners();
  }

  void cycleRepeat() {
    _repeat = LoopKind.values[(_repeat.index + 1) % LoopKind.values.length];
    notifyListeners();
  }

  // ---------- Speed / Sleep ----------
  void setSpeed(double v) {
    _speed = v;
    player.setSpeed(v);
    notifyListeners();
  }

  /// null = off, Duration.zero = gaan shesh hole
  void setSleep(Duration? d) {
    _sleepTimer?.cancel();
    _sleepAt = null;
    _sleepAtEnd = false;
    if (d == Duration.zero) {
      _sleepAtEnd = true;
    } else if (d != null) {
      _sleepAt = DateTime.now().add(d);
      _sleepTimer = Timer(d, () {
        player.pause();
        _sleepAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  // ---------- Playback ----------
  Future<void> _playAt(int i) async {
    if (i < 0 || i >= _queue.length) return;
    final token = ++_token;
    _index = i;
    _resolving = true;
    _error = null;
    notifyListeners();

    final v = _queue[i];
    unawaited(_loadScheme(v, token));

    Object? lastError;
    var ok = false;
    yt.playbackStart();
    try {
      await player.stop();
      final item = MediaItem(
        id: v.id,
        title: v.cleanTitle,
        artist: v.cleanArtist,
        artUri: Uri.parse(v.artFallback),
        duration: v.duration,
      );
      handler?.setItem(item);
      if (Platform.isAndroid) {
        // Android: NewPipe stream. Cache kora link expire hoye gele ekbar notun kore try.
        for (var attempt = 0; attempt < 2 && !ok; attempt++) {
          try {
            final streams = await yt
                .newPipeStreams(v.id, force: attempt == 1)
                .timeout(const Duration(seconds: 40));
            debugPrint('[Sur] ${v.id} newpipe: ${streams.length} audio streams (try ${attempt + 1})');
            for (final s in streams.take(2)) {
              if (token != _token) return;
              try {
                await player
                    .setAudioSource(AudioSource.uri(Uri.parse(s.url), headers: s.headers, tag: item))
                    .timeout(const Duration(seconds: 15));
                if (token != _token) return;
                player.play(); // await korbo na
                ok = true;
                break;
              } catch (e) {
                lastError = e;
                debugPrint('[Sur] ${v.id} player failed: $e');
                try {
                  await player.stop();
                } catch (_) {}
              }
            }
          } catch (e) {
            lastError = e;
            debugPrint('[Sur] ${v.id} newpipe failed: ${e.toString().split('\n').first}');
          }
        }
      } else {
        // iOS: youtube_explode path
        await for (final info in yt.audioStreams(VideoId(v.id))) {
          if (token != _token) return;
          if (!await yt.probe(info)) continue;
          if (token != _token) return;
          try {
            await player.setAudioSource(YtAudioSource(yt.yt, info, tag: item));
            if (token != _token) return;
            player.play();
            ok = true;
            break;
          } catch (e) {
            lastError = e;
            debugPrint('[Sur] ${v.id} player failed: $e');
          }
        }
      }
      if (ok) {
        player.setSpeed(_speed);
        library.addRecent(v);
        _prefetchNext(token);
      } else if (token == _token) {
        debugPrint('[Sur] all clients failed for ${v.id}: $lastError');
        var why = (lastError ?? 'no audio streams returned').toString().split('\n').first;
        if (why.length > 140) why = why.substring(0, 140);
        _error = 'Couldn\'t play this track.\n[$why]';
      }
    } catch (e) {
      debugPrint('[Sur] play error: $e');
      if (token == _token) _error = 'Couldn\'t play this track. Try another one.';
    } finally {
      yt.playbackEnd();
      if (token == _token) {
        _resolving = false;
        notifyListeners();
      }
    }
  }

  /// Porer gaan er stream link age theke ber kore rakhi — next dile sathe sathe baje.
  void _prefetchNext(int token) {
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (token != _token) return;
      final n = _index + 1 < _queue.length ? _index + 1 : (_repeat == LoopKind.all ? 0 : -1);
      if (n >= 0 && n < _queue.length) yt.prefetch(_queue[n].id);
      // tar porer gaan-o (ektu pore), jate skip korleo druto baje
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (token != _token) return;
        final n2 = n + 1;
        if (n >= 0 && n2 < _queue.length) yt.prefetch(_queue[n2].id);
      });
    });
  }

  Future<void> _loadScheme(Track v, int token) async {
    try {
      final cs = await ColorScheme.fromImageProvider(
        provider: CachedNetworkImageProvider(v.thumb),
        brightness: Brightness.dark,
      );
      if (token == _token) scheme.value = cs;
    } catch (_) {/* default theme thakbe */}
  }

  void togglePlay() => player.playing ? player.pause() : player.play();

  void next({bool auto = false}) {
    if (auto && _sleepAtEnd) {
      _sleepAtEnd = false;
      player.pause();
      player.seek(Duration.zero);
      notifyListeners();
      return;
    }
    if (auto && _repeat == LoopKind.one) {
      player.seek(Duration.zero);
      player.play();
      return;
    }
    if (_index + 1 < _queue.length) {
      _playAt(_index + 1);
    } else if (_repeat == LoopKind.all && _queue.isNotEmpty) {
      _playAt(0);
    } else if (auto) {
      player.pause();
      player.seek(Duration.zero);
    }
  }

  void previous() {
    if (player.position > const Duration(seconds: 3) || _index <= 0) {
      player.seek(Duration.zero);
    } else {
      _playAt(_index - 1);
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    _sleepTimer?.cancel();
    player.dispose();
    scheme.dispose();
    yt.dispose();
    super.dispose();
  }
}

/// Widget tree te controller pouchanor jonno.
class PlayerScope extends InheritedNotifier<PlayerController> {
  const PlayerScope({super.key, required PlayerController controller, required super.child})
      : super(notifier: controller);

  /// Change hole rebuild hobe
  static PlayerController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()!.notifier!;

  /// Shudhu action er jonno (rebuild chara)
  static PlayerController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerScope>()!.notifier!;
}

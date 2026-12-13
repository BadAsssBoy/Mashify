import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../core/music_filter.dart';
import '../models/track.dart';
import 'chunked_source.dart';
import 'audio_handler.dart';
import 'library_controller.dart';
import 'lyrics_service.dart';
import 'yt_service.dart';

enum LoopKind { off, all, one }

/// Queue, playback, shuffle/repeat, sleep timer and dynamic color, all in one place.
class PlayerController extends ChangeNotifier {
  PlayerController(this.yt, this.library) {
    _sub = player.processingStateStream.listen((st) {
      if (st == ProcessingState.completed) _onCompleted();
    });
    // On a player error (expired stream link / dropped connection), retry automatically
    _errSub = player.playbackEventStream.listen((_) {}, onError: (Object e, StackTrace _) {
      debugPrint('[Mashify] player error: $e');
      _recover('player error');
    });
    _watch = Timer.periodic(const Duration(seconds: 4), (_) => _tick());
    // CPU/Wi-Fi stay awake during playback, so music doesn't stop in the background
    _keepSub = player.playingStream.distinct().listen(_setKeepAwake);
  }

  late final StreamSubscription<bool> _keepSub;

  Future<void> _setKeepAwake(bool on) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const MethodChannel('sur/newpipe').invokeMethod('setKeepAwake', {'on': on});
    } catch (e) {
      debugPrint('[Mashify] keepAwake failed: $e');
    }
  }

  final YtService yt;
  final LibraryController library;

  /// Notification / control center (set from main.dart)
  MashifyHandler? handler;

  // On Android the headers go straight to ExoPlayer (no proxy)
  final AudioPlayer player = AudioPlayer(
    useProxyForRequestHeaders: false,
    // Large buffer, so playback doesn't stall when the network is a bit slow
    audioLoadConfiguration: const AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 30),
        maxBufferDuration: Duration(seconds: 90),
        // start after 0.6s of audio instead of 2s; the big min/max buffer still prevents stalls
        bufferForPlaybackDuration: Duration(milliseconds: 600),
        bufferForPlaybackAfterRebufferDuration: Duration(seconds: 5),
        backBufferDuration: Duration(seconds: 15),
      ),
      darwinLoadControl: DarwinLoadControl(preferredForwardBufferDuration: Duration(seconds: 60)),
    ),
  );

  /// Color scheme made from the artwork of the playing song
  final ValueNotifier<ColorScheme?> scheme = ValueNotifier(null);

  late final StreamSubscription<ProcessingState> _sub;
  late final StreamSubscription<PlaybackEvent> _errSub;
  Timer? _watch;
  bool _recovering = false;
  int _recoverCount = 0;
  DateTime _lastRecoverAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _stallSince;
  Duration _lastPos = Duration.zero;
  int _lowVolTicks = 0;
  List<Track> _queue = [];
  List<Track> _original = []; // restore this order when shuffle is turned off
  int _index = -1;
  int _token = 0; // on a quick tap, discard the old request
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
  /// Returns the source list again (grown), so the queue can continue past what was loaded at tap time.
  Future<List<Track>> Function()? _loadMore;
  bool _extending = false;

  Future<void> playFrom(List<Track> list, int i,
      {bool shuffled = false, Future<List<Track>> Function()? loadMore}) {
    if (list.isEmpty) return Future.value();
    _loadMore = loadMore;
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

  /// "Shuffle play" button: starts with random songs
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

  /// ReorderableListView's (oldIndex, newIndex) semantics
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

  /// null = off, Duration.zero = when the song ends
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
  MediaItem _itemFor(Track v) => MediaItem(
        id: v.id,
        title: v.cleanTitle,
        artist: v.cleanArtist,
        artUri: Uri.parse(v.artFallback),
        duration: v.duration,
      );

  /// Songs that got a 403 on chunked streaming: they play via the direct stream.
  final Set<String> _noChunk = {};

  /// Resolves the stream link and gives it to the player. With [start], begins from that position (recovery).
  /// true = playback has started.
  Future<bool> _startSource(Track v, MediaItem item, int token,
      {bool force = false, Duration? start}) async {
    Object? lastError;
    var ok = false;
    if (Platform.isAndroid) {
      for (var attempt = 0; attempt < 2 && !ok; attempt++) {
        try {
          final streams = await yt
              .newPipeStreams(v.id, force: force || attempt == 1)
              .timeout(const Duration(seconds: 40));
          debugPrint('[Mashify] ${v.id} newpipe: ${streams.length} audio streams (try ${attempt + 1})');
          // 1) chunked (small pieces) 2) direct link: if the first fails, the next
          final top = streams.take(2).toList();
          // If this song's chunks get a 403, use the direct link next time (including recovery)
          final skipChunk = _noChunk.contains(v.id);
          final candidates = <(NpStream, bool)>[
            if (top.isNotEmpty && !skipChunk) (top[0], true),
            if (top.isNotEmpty) (top[0], false),
            if (top.length > 1) (top[1], false),
          ];
          for (final (s, chunked) in candidates) {
            if (token != _token) return false;
            try {
              final AudioSource src = chunked
                  ? ChunkedHttpSource(
                      url: s.url,
                      headers: s.headers,
                      mime: s.mime,
                      tag: item,
                      onForbidden: () => _noChunk.add(v.id),
                      refresh: () async {
                        // get a fresh link (force): only if the format/bitrate matches, otherwise the chunk sizes won't line up
                        final fresh = await yt.newPipeStreams(v.id, force: true);
                        for (final f in fresh) {
                          if (f.mime == s.mime && f.bitrate == s.bitrate) {
                            return (url: f.url, headers: f.headers);
                          }
                        }
                        return null;
                      })
                  : AudioSource.uri(Uri.parse(s.url), headers: s.headers, tag: item);
              await player
                  .setAudioSource(src, initialPosition: start)
                  .timeout(const Duration(seconds: 15));
              if (token != _token) return false;
              player.play(); // don't await
              ok = true;
              debugPrint('[Mashify] ${v.id} playing via ${chunked ? "chunked" : "direct"} stream');
              break;
            } catch (e) {
              lastError = e;
              debugPrint('[Mashify] ${v.id} player failed (${chunked ? "chunked" : "direct"}): $e');
              try {
                await player.stop();
              } catch (_) {}
            }
          }
        } catch (e) {
          lastError = e;
          debugPrint('[Mashify] ${v.id} newpipe failed: ${e.toString().split('\n').first}');
        }
      }
    } else {
      // iOS: youtube_explode path
      await for (final info in yt.audioStreams(VideoId(v.id))) {
        if (token != _token) return false;
        if (!await yt.probe(info)) continue;
        if (token != _token) return false;
        try {
          await player.setAudioSource(YtAudioSource(yt.yt, info, tag: item), initialPosition: start);
          if (token != _token) return false;
          player.play();
          ok = true;
          break;
        } catch (e) {
          lastError = e;
          debugPrint('[Mashify] ${v.id} player failed: $e');
        }
      }
    }
    if (!ok && token == _token) {
      debugPrint('[Mashify] all clients failed for ${v.id}: $lastError');
      var why = (lastError ?? 'no audio streams returned').toString().split('\n').first;
      if (why.length > 140) why = why.substring(0, 140);
      _error = 'Couldn\'t play this track.\n[$why]';
    }
    return ok;
  }

  /// Autoplay: when only a few songs remain, append more so Next never runs dry
  /// (like Spotify / YT Music). First the source list's next page, otherwise songs by the same artist.
  Future<void> _maybeExtend() async {
    if (_extending || _index < 0 || _queue.length - _index > 3) return;
    _extending = true;
    try {
      final seen = _queue.map((t) => t.id).toSet();
      var add = <Track>[];
      final more = _loadMore;
      if (more != null) {
        try {
          add = (await more()).where((t) => !seen.contains(t.id)).toList();
        } catch (_) {/* fall back to the artist mix */}
      }
      if (add.isEmpty) add = await _artistMix(seen);
      if (add.isEmpty) return;
      add = add.take(20).toList();
      _queue.addAll(add);
      _original.addAll(add);
      debugPrint('[Mashify] autoplay: +${add.length} songs');
      notifyListeners();
    } finally {
      _extending = false;
    }
  }

  /// More songs by the current artist (single songs only), skipping ones already queued.
  Future<List<Track>> _artistMix(Set<String> seen) async {
    final cur = current;
    if (cur == null || yt.searchBlocked) return const [];
    for (final q in [cur.cleanArtist, '${cur.cleanArtist} ${cur.cleanTitle}']) {
      if (q.trim().isEmpty) continue;
      try {
        final f = await MusicFilter.search(yt, q);
        final fresh = MusicFilter.clean(f.items).where((t) => !seen.contains(t.id)).toList();
        if (fresh.length >= 3) return fresh;
      } catch (_) {/* try the next query */}
    }
    return const [];
  }

  Future<void> _playAt(int i) async {
    if (i < 0 || i >= _queue.length) return;
    final token = ++_token;
    _index = i;
    unawaited(_maybeExtend());
    yt.cancelPrefetch();
    _resolving = true;
    _error = null;
    _recoverCount = 0;
    _stallSince = null;
    _lastPos = Duration.zero;
    notifyListeners();

    final v = _queue[i];
    unawaited(_loadScheme(v, token));

    yt.playbackStart();
    try {
      yt.prefetch(v.id); // start resolving the link without waiting for stop()
      await player.stop();
      final item = _itemFor(v);
      handler?.setItem(item);
      final ok = await _startSource(v, item, token);
      if (ok) {
        player.setSpeed(_speed);
        library.addRecent(v);
        _prefetchNext(token);
        // No battery popup: like Spotify/YT Music, it works with a foreground service + wake lock
        // Lyrics are ready in advance, so they show instantly when the Lyrics tab opens
        unawaited(LyricsService.fetch(v).then<void>((_) {}, onError: (_) {}));
      }
    } catch (e) {
      debugPrint('[Mashify] play error: $e');
      if (token == _token) _error = 'Couldn\'t play this track. Try another one.';
    } finally {
      yt.playbackEnd();
      if (token == _token) {
        _resolving = false;
        notifyListeners();
      }
    }
  }

  /// Once, right after the first song plays: asks Android to let Mashify run in the background.
  Future<void> _askBatteryOnce() async {
    if (!Platform.isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('mashify_battery_asked') ?? false) return;
      const ch = MethodChannel('sur/newpipe');
      if (await ch.invokeMethod<bool>('isIgnoringBattery') ?? false) {
        await prefs.setBool('mashify_battery_asked', true);
        return;
      }
      await prefs.setBool('mashify_battery_asked', true);
      await Future<void>.delayed(const Duration(seconds: 3));
      await ch.invokeMethod('requestIgnoreBattery');
    } catch (_) {}
  }

  // ---------- Auto recovery (mute / stalled / ended early) ----------
  /// The song ended, but check that it really did.
  void _onCompleted() {
    final v = current;
    final pos = player.position;
    final real = player.duration; // the audio file's own duration
    final listed = v?.duration; // the duration listed on YouTube
    debugPrint('[Mashify] completed at ${pos.inSeconds}s (audio ${real?.inSeconds}s, listed ${listed?.inSeconds}s)');
    if (v != null && !_recovering && !_resolving && _recoverCount < 3 && pos > const Duration(seconds: 2)) {
      // If it ends 3s+ before the audio file's duration, the connection was cut
      final cut = real != null && real - pos > const Duration(seconds: 3);
      final cutListed = listed != null && listed - pos > const Duration(seconds: 12);
      if (cut || (real == null && cutListed)) {
        _recover('ended early at ${pos.inSeconds}s');
        return;
      }
    }
    next(auto: true);
  }

  /// Plays again from the previous position with a fresh stream link.
  Future<void> _recover(String why) async {
    final v = current;
    if (v == null || _resolving || _recovering) return;
    if (DateTime.now().difference(_lastRecoverAt) > const Duration(minutes: 3)) _recoverCount = 0;
    if (_recoverCount >= 3) {
      // With no internet, retry every 30s (even in the background)
      if (DateTime.now().difference(_lastRecoverAt) < const Duration(seconds: 30)) return;
      _recoverCount = 2;
    }
    _recoverCount++;
    _lastRecoverAt = DateTime.now();
    _recovering = true;
    final token = _token;
    final pos = player.position == Duration.zero ? _lastPos : player.position;
    debugPrint('[Mashify] recovering ($why) at ${pos.inSeconds}s, try $_recoverCount');
    yt.playbackStart();
    try {
      final item = _itemFor(v);
      final ok = await _startSource(v, item, token, force: true, start: pos);
      if (ok) {
        _error = null;
        player.setSpeed(_speed);
      }
    } catch (e) {
      debugPrint('[Mashify] recover failed: $e');
    } finally {
      yt.playbackEnd();
      _recovering = false;
      _stallSince = null;
      notifyListeners();
    }
  }

  /// Every 4 seconds: checks whether playback is running but the position isn't advancing (silent / frozen).
  void _tick() {
    if (current == null || _resolving || _recovering) return;
    // If the volume got stuck low (ducked), fix it
    if (player.playing && player.volume < 1.0) {
      if (++_lowVolTicks >= 3) {
        player.setVolume(1.0);
        _lowVolTicks = 0;
      }
    } else {
      _lowVolTicks = 0;
    }
    if (!player.playing) {
      _stallSince = null;
      return;
    }
    final st = player.processingState;
    if (st == ProcessingState.completed) return;
    final pos = player.position;
    if (st == ProcessingState.ready && pos != _lastPos) {
      _lastPos = pos;
      _stallSince = null;
      return;
    }
    _lastPos = pos;
    _stallSince ??= DateTime.now();
    final limit = (st == ProcessingState.buffering || st == ProcessingState.loading)
        ? const Duration(seconds: 15)
        : const Duration(seconds: 10);
    if (DateTime.now().difference(_stallSince!) > limit) {
      _stallSince = null;
      _recover('stalled in ${st.name}');
    }
  }

  /// Resolves the next song's stream link in advance, so it plays instantly when next is pressed.
  void _prefetchNext(int token) {
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (token != _token) return;
      final n = _index + 1 < _queue.length ? _index + 1 : (_repeat == LoopKind.all ? 0 : -1);
      if (n >= 0 && n < _queue.length) {
        yt.prefetch(_queue[n].id);
        unawaited(LyricsService.fetch(_queue[n]).then<void>((_) {}, onError: (_) {}));
      }
      // and the song after that (a bit later), so skipping is fast too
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
    } catch (_) {/* keep the default theme */}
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
    _errSub.cancel();
    _keepSub.cancel();
    _setKeepAwake(false);
    _watch?.cancel();
    _sleepTimer?.cancel();
    player.dispose();
    scheme.dispose();
    yt.dispose();
    super.dispose();
  }
}

/// Gets the controller into the widget tree.
class PlayerScope extends InheritedNotifier<PlayerController> {
  const PlayerScope({super.key, required PlayerController controller, required super.child})
      : super(notifier: controller);

  /// Rebuilds when it changes
  static PlayerController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()!.notifier!;

  /// Only for actions (no rebuild)
  static PlayerController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerScope>()!.notifier!;
}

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
import 'abr.dart';
import 'audio_cache.dart';
import 'chunked_source.dart';
import 'power_policy.dart';
import 'audio_handler.dart';
import 'library_controller.dart';
import 'lyrics_service.dart';
import 'net_state.dart';
import 'quality.dart';
import 'yt_service.dart';
import 'downloads.dart';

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
    // Connection lost / back (Wi-Fi <-> mobile data too): react right away instead of waiting for a stall
    NetState.info.addListener(_onNet);
    // Gapless: the player moves on to the queued next song by itself
    _idxSub = player.currentIndexStream.listen(_onIndex);
    // Stable volume is an effect on the player's audio session: (re)attach when the session is known
    _sessSub = player.androidAudioSessionIdStream.listen((_) => applyStableVolume());
  }

  /// Turns the "Stable volume" audio effect on or off, following the setting.
  Future<void> applyStableVolume() async {
    if (!Platform.isAndroid) return;
    final id = player.androidAudioSessionId;
    if (id == null) return;
    try {
      final ok = await const MethodChannel('sur/newpipe')
          .invokeMethod<bool>('stableVolume', {'session': id, 'on': PlaybackPrefs.stableVolume});
      if (PlaybackPrefs.stableVolume) {
        debugPrint('[Mashify] stable volume: ${ok == true ? "on" : "not supported on this phone"}');
      }
    } catch (e) {
      debugPrint('[Mashify] stable volume failed: $e');
    }
  }

  bool _wasOnline = true;

  void _onNet() {
    final on = NetState.online;
    final back = on && !_wasOnline;
    _wasOnline = on;
    if (!back) return;
    final v = current;
    if (v == null || _resolving || _recovering) return;
    final st = player.processingState;
    final stuck = st == ProcessingState.buffering || st == ProcessingState.loading || st == ProcessingState.idle;
    // Only when playback is waiting for data (or failed): a song playing from its buffer is left alone
    if (_error != null || (player.playing && stuck)) {
      debugPrint('[Mashify] net: connection is back, resuming');
      _recoverCount = 0;
      _recover('network back');
    }
  }

  late final StreamSubscription<bool> _keepSub;
  late final StreamSubscription<int?> _idxSub;
  late final StreamSubscription<int?> _sessSub;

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
    _dropNext();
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
    _dropNext();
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
    _dropNext();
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
    _dropNext();
    notifyListeners();
  }

  void cycleRepeat() {
    _repeat = LoopKind.values[(_repeat.index + 1) % LoopKind.values.length];
    _dropNext(); // the queued next song may no longer be the right one (repeat one / all)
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
      _dropNext(); // stop after this song: nothing may be queued behind it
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

  ChunkedHttpSource _chunkedFor(Track v, NpStream s, MediaItem item) => ChunkedHttpSource(
        url: s.url,
        headers: s.headers,
        mime: s.mime,
        tag: item,
        onForbidden: () => _noChunk.add(v.id),
        cacheId: v.id,
        head: AudioCache.head(v.id, s),
        refresh: () async {
          // get a fresh link (force): only if the format/bitrate matches, otherwise the chunk sizes won't line up
          final fresh = await yt.newPipeStreams(v.id, force: true);
          for (final f in fresh) {
            if (f.mime == s.mime && f.bitrate == s.bitrate) {
              return (url: f.url, headers: f.headers);
            }
          }
          return null;
        },
      );

  // ---------- Fade between songs ----------
  // The old song fades out over its last seconds and the next one fades in. (A real overlap needs two
  // players at the same time, which doesn't fit the single player the notification and screens use.)
  Timer? _fadeTimer;
  DateTime? _fadeInStart;
  bool _fadeInNext = false; // the next song starts by itself: fade it in
  bool _manualSkip = false; // Next was pressed: no fade

  int get _fadeMs => PlaybackPrefs.fadeSecs * 1000;

  void _startFade() {
    if (_fadeMs <= 0) return;
    _fadeTimer ??= Timer.periodic(const Duration(milliseconds: 150), (_) => _fadeStep());
  }

  /// Stops the fade timer without touching the volume.
  void _haltFade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _fadeInStart = null;
  }

  /// Stops the fade and brings the volume back to normal.
  void _stopFade() {
    _haltFade();
    if (player.volume != 1.0) unawaited(player.setVolume(1.0));
  }

  void _fadeStep() {
    final ms = _fadeMs;
    if (ms <= 0 || !player.playing) {
      _stopFade();
      return;
    }
    var vol = 1.0;
    final start = _fadeInStart;
    if (start != null) {
      final e = DateTime.now().difference(start).inMilliseconds;
      if (e >= ms) {
        _fadeInStart = null;
      } else {
        vol = math.min(vol, e / ms);
      }
    }
    final total = player.duration ?? current?.duration;
    if (total != null && _repeat != LoopKind.one && _nextIndex() >= 0) {
      final left = (total - player.position).inMilliseconds;
      if (left < ms) vol = math.min(vol, math.max(0.0, left / ms));
    }
    if (vol >= 1.0 && _fadeInStart == null) {
      _stopFade(); // nothing left to fade
      return;
    }
    unawaited(player.setVolume(vol));
  }

  // ---------- Gapless playback ----------
  // The player holds a small playlist: the playing song, and (in the last ~25 s) the next one already
  // prepared behind it. When the song ends the player moves on by itself, with no pause.
  ConcatenatingAudioSource? _playlist;
  Track? _gaplessTrack; // the song queued behind the current one
  int _gaplessIndex = -1; // its place in the queue
  bool _gaplessBusy = false;

  bool get _gaplessOn => Platform.isAndroid && PlaybackPrefs.gapless;

  /// Gives a source to the player (wrapped in the gapless playlist when that is on).
  Future<void> _setSource(AudioSource src, Duration? start) async {
    _gaplessTrack = null;
    _gaplessIndex = -1;
    if (!_gaplessOn) {
      _playlist = null;
      await player.setAudioSource(src, initialPosition: start);
      return;
    }
    final pl = ConcatenatingAudioSource(children: [src]);
    _playlist = pl;
    await player.setAudioSource(pl, initialPosition: start);
  }

  /// The source for a song that is not playing yet (a saved copy, or the best stream).
  Future<AudioSource?> _buildSource(Track v) async {
    final item = _itemFor(v);
    final local = await Downloads.I.fileOf(v.id) ?? await AudioCache.file(v.id);
    if (local != null) return AudioSource.uri(Uri.file(local.path), tag: item);
    if (!NetState.online) return null;
    final streams = await yt.newPipeStreams(v.id).timeout(const Duration(seconds: 30));
    final top = Abr.order(streams, log: true);
    if (top.isEmpty) return null;
    final s = top.first;
    if (_noChunk.contains(v.id)) return AudioSource.uri(Uri.parse(s.url), headers: s.headers, tag: item);
    return _chunkedFor(v, s, item);
  }

  /// Index the song after the current one has in the queue, or -1 (the end).
  int _nextIndex() {
    if (_index + 1 < _queue.length) return _index + 1;
    return (_repeat == LoopKind.all && _queue.length > 1) ? 0 : -1;
  }

  /// Called every few seconds: near the end of a song, put the next one behind it.
  void _maybeAppendNext() {
    final pl = _playlist;
    if (!_gaplessOn) {
      if (_gaplessTrack != null) _dropNext();
      return;
    }
    if (pl == null || _gaplessTrack != null || _gaplessBusy) return;
    if (_repeat == LoopKind.one || _sleepAtEnd) return;
    if (player.processingState != ProcessingState.ready) return;
    final total = player.duration ?? current?.duration;
    if (total == null || total - player.position > const Duration(seconds: 25)) return;
    unawaited(_appendNext(pl));
  }

  Future<void> _appendNext(ConcatenatingAudioSource pl) async {
    final n = _nextIndex();
    if (n < 0) return;
    final t = _queue[n];
    final token = _token;
    _gaplessBusy = true;
    try {
      final src = await _buildSource(t);
      if (src == null || token != _token || !identical(pl, _playlist)) return;
      // the queue may have changed while the source was being prepared
      final n2 = _nextIndex();
      if (n2 != n || _queue[n2].id != t.id || (player.currentIndex ?? 0) != 0 || _gaplessTrack != null) return;
      await pl.add(src);
      if (token != _token || !identical(pl, _playlist)) return;
      _gaplessTrack = t;
      _gaplessIndex = n;
      debugPrint('[Mashify] gapless: ${t.id} is ready behind the current song');
    } catch (e) {
      debugPrint('[Mashify] gapless: couldn\'t queue the next song: ${e.toString().split('\n').first}');
    } finally {
      _gaplessBusy = false;
    }
  }

  /// Takes the queued next song out again (the queue, repeat or sleep timer changed).
  void _dropNext() {
    final pl = _playlist;
    if (pl == null || _gaplessTrack == null) return;
    _gaplessTrack = null;
    _gaplessIndex = -1;
    // only while the first song is still the one playing
    if (pl.length > 1 && (player.currentIndex ?? 0) == 0) {
      unawaited(pl.removeAt(1).then<void>((_) {}, onError: (_) {}));
    }
  }

  /// The player moved to another item of the playlist: the queued song has started, with no gap.
  void _onIndex(int? i) {
    final pl = _playlist;
    final t = _gaplessTrack;
    if (pl == null || t == null || i == null || i < 1) return;
    _gaplessTrack = null;
    var n = _gaplessIndex;
    _gaplessIndex = -1;
    if (n < 0 || n >= _queue.length || _queue[n].id != t.id) n = _queue.indexWhere((x) => x.id == t.id);
    if (n < 0) return;
    if (_recoverCount == 0) Abr.onGood(); // the song before was smooth
    final token = ++_token;
    _index = n;
    _recoverCount = 0;
    _error = null;
    _stallSince = null;
    _lastPos = Duration.zero;
    debugPrint('[Mashify] gapless: now playing ${t.id}');
    if (_fadeMs > 0 && !_manualSkip) {
      _fadeInStart = DateTime.now(); // the old song faded out: fade the new one in
      _startFade();
    } else {
      _stopFade();
    }
    _manualSkip = false;
    handler?.setItem(_itemFor(t));
    library.addRecent(t);
    unawaited(_loadScheme(t, token));
    _prefetchNext(token);
    LyricsService.warm(t);
    unawaited(_maybeExtend());
    notifyListeners();
    // the finished song leaves the playlist
    unawaited(pl.removeAt(0).then<void>((_) {}, onError: (_) {}));
  }

  /// Resolves the stream link and gives it to the player. With [start], begins from that position (recovery).
  /// true = playback has started.
  Future<bool> _startSource(Track v, MediaItem item, int token,
      {bool force = false, Duration? start}) async {
    Object? lastError;
    var ok = false;
    if (Platform.isAndroid) {
      // A full copy on the phone (a download, or a song played to the end before):
      // starts instantly and works offline
      final downloaded = await Downloads.I.fileOf(v.id);
      final saved = downloaded ?? await AudioCache.file(v.id);
      if (saved != null) {
        try {
          await _setSource(AudioSource.uri(Uri.file(saved.path), tag: item), start)
              .timeout(const Duration(seconds: 10));
          if (token != _token) return false;
          player.play(); // don't await
          ok = true;
          debugPrint('[Mashify] ${v.id} playing from ${downloaded != null ? "downloads" : "disk cache"}');
        } catch (e) {
          debugPrint('[Mashify] ${v.id} local copy failed: ${e.toString().split('\n').first}');
          try {
            await player.stop();
          } catch (_) {}
          try {
            if (downloaded != null) {
              await Downloads.I.remove(v.id); // broken download
            } else {
              await saved.delete(); // broken cache copy
            }
          } catch (_) {}
        }
      }
      // Offline and not saved on the phone: don't wait for network timeouts
      final offline = !NetState.online;
      if (!ok && offline) lastError = 'offline';
      for (var attempt = 0; attempt < 2 && !ok && !offline; attempt++) {
        try {
          final streams = await yt
              .newPipeStreams(v.id, force: force || attempt == 1)
              .timeout(const Duration(seconds: 40));
          debugPrint('[Mashify] ${v.id} newpipe: ${streams.length} audio streams (try ${attempt + 1})');
          // 1) chunked (small pieces) 2) direct link: if the first fails, the next
          // adaptive bitrate: the quality the connection can carry first, lower ones as fallbacks
          final top = Abr.order(streams, log: true).take(2).toList();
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
                  ? _chunkedFor(v, s, item)
                  : AudioSource.uri(Uri.parse(s.url), headers: s.headers, tag: item);
              await _setSource(src, start).timeout(const Duration(seconds: 15));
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
      _playlist = null;
      debugPrint('[Mashify] all clients failed for ${v.id}: $lastError');
      var why = (lastError ?? 'no audio streams returned').toString().split('\n').first;
      if (why.length > 140) why = why.substring(0, 140);
      _error = !NetState.online
          ? 'You\'re offline. This song isn\'t saved on your phone.'
          : 'Couldn\'t play this track.\n[$why]';
    }
    return ok;
  }

  /// Autoplay: when only a few songs remain, append more so Next never runs dry
  /// (like Spotify / YT Music). First the source list's next page, otherwise songs by the same artist.
  Future<void> _maybeExtend() async {
    // Offline there is nothing to fetch: the queue just ends after the last saved song
    if (_extending || _index < 0 || _queue.length - _index > 3 || !NetState.online) return;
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
    _manualSkip = false;
    if (_fadeInNext && _fadeMs > 0) {
      _haltFade();
      unawaited(player.setVolume(0.0)); // starts silent, then fades in
    } else {
      _fadeInNext = false;
      _stopFade();
    }
    unawaited(_maybeExtend());
    yt.cancelPrefetch();
    unawaited(PowerPolicy.refresh());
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
      // start resolving the link without waiting for stop() (not needed when a full copy is on disk)
      if (!Downloads.I.has(v.id)) {
        unawaited(AudioCache.file(v.id).then<void>((f) {
          if (f == null) yt.prefetch(v.id);
        }, onError: (_) => yt.prefetch(v.id)));
      }
      await player.stop();
      final item = _itemFor(v);
      handler?.setItem(item);
      final ok = await _startSource(v, item, token);
      if (ok) {
        player.setSpeed(_speed);
        if (_fadeInNext) {
          _fadeInNext = false;
          _fadeInStart = DateTime.now();
          _startFade();
        }
        library.addRecent(v);
        _prefetchNext(token);
        // No battery popup: like Spotify/YT Music, it works with a foreground service + wake lock
        // Lyrics are ready in advance, so they show instantly when the Lyrics tab opens
        LyricsService.warm(v);
      } else if (token == _token && !NetState.online) {
        // Offline: jump to the next song that is saved on the phone instead of stopping
        final j = await _nextLocal(i);
        if (j != null && token == _token) {
          debugPrint('[Mashify] offline: skipping to a saved song');
          unawaited(_playAt(j));
          return;
        }
      }
    } catch (e) {
      debugPrint('[Mashify] play error: $e');
      if (token == _token) _error = 'Couldn\'t play this track. Try another one.';
    } finally {
      yt.playbackEnd();
      if (token == _token) {
        if (_fadeInNext) {
          _fadeInNext = false; // the song didn't start: back to normal volume
          _stopFade();
        }
        _resolving = false;
        notifyListeners();
      }
    }
  }

  /// Is a full copy of this song on the phone (so it plays without internet)?
  Future<bool> _isLocal(String id) async => Downloads.I.has(id) || (await AudioCache.file(id)) != null;

  /// Index of the next queued song that can play offline, or null.
  Future<int?> _nextLocal(int from) async {
    for (var j = from + 1; j < _queue.length; j++) {
      if (await _isLocal(_queue[j].id)) return j;
    }
    return null;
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
    if (_recoverCount == 0) Abr.onGood(); // a smooth song: quality may go back up
    if (_fadeMs > 0) _fadeInNext = true; // the next song fades in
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
    if (why.startsWith('stalled')) Abr.onStall(); // buffering ran dry: lower quality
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
    if (player.playing && player.volume < 1.0 && _fadeTimer == null) {
      if (++_lowVolTicks >= 3) {
        player.setVolume(1.0);
        _lowVolTicks = 0;
      }
    } else {
      _lowVolTicks = 0;
    }
    _maybeAppendNext();
    if (_fadeMs <= 0) {
      if (_fadeTimer != null) _stopFade();
    } else if (player.playing && _fadeTimer == null && _repeat != LoopKind.one) {
      // close to the end of the song: start the fade-out timer
      final total = player.duration ?? current?.duration;
      if (total != null && _nextIndex() >= 0 && total - player.position < Duration(milliseconds: _fadeMs + 6000)) {
        _startFade();
      }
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
      if (token != _token || !NetState.online) return;
      final n = _index + 1 < _queue.length ? _index + 1 : (_repeat == LoopKind.all ? 0 : -1);
      if (n >= 0 && n < _queue.length) {
        if (!Downloads.I.has(_queue[n].id) && (NetState.onWifi || PlaybackPrefs.prefetchMobile)) {
          yt.prefetchWithHead(_queue[n].id);
        }
        LyricsService.warm(_queue[n]);
      }
      // On Wi-Fi also the song after that (a bit later), so skipping is fast too.
      // On mobile data only the next one, to save data.
      if (!NetState.onWifi) return;
      Future<void>.delayed(const Duration(seconds: 6), () {
        if (token != _token) return;
        final n2 = n + 1;
        if (n >= 0 && n2 < _queue.length && !Downloads.I.has(_queue[n2].id)) yt.prefetchWithHead(_queue[n2].id);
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
      _fadeInNext = false;
      _stopFade();
      player.pause();
      player.seek(Duration.zero);
      notifyListeners();
      return;
    }
    if (auto && _repeat == LoopKind.one) {
      _fadeInNext = false;
      _stopFade();
      player.seek(Duration.zero);
      player.play();
      return;
    }
    // The next song is already prepared behind this one: switch to it right away
    if (!auto && _gaplessTrack != null && _gaplessIndex == _index + 1 && !_resolving && !_recovering) {
      _manualSkip = true;
      player.seekToNext();
      return;
    }
    if (_index + 1 < _queue.length) {
      _playAt(_index + 1);
    } else if (_repeat == LoopKind.all && _queue.isNotEmpty) {
      _playAt(0);
    } else if (auto) {
      _fadeInNext = false;
      _stopFade();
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
    _idxSub.cancel();
    _sessSub.cancel();
    _fadeTimer?.cancel();
    NetState.info.removeListener(_onNet);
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

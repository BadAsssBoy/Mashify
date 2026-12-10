import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import 'player_controller.dart';

/// Bridge for the notification / lock screen / control center.
/// Previous, Play/Pause, Next and seek all go from here to the app's queue.
class MashifyHandler extends BaseAudioHandler with SeekHandler {
  MashifyHandler(this._c) {
    final p = _c.player;
    p.playbackEventStream.listen((_) => _broadcast());
    p.playerStateStream.listen((_) => _broadcast());
    _c.addListener(_broadcast); // when the queue / loading state changes
  }

  final PlayerController _c;

  AudioPlayer get _p => _c.player;

  void _broadcast() {
    final playing = _p.playing;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.skipToPrevious,
        MediaAction.skipToNext,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: _c.isResolving
          ? AudioProcessingState.loading
          : const {
              ProcessingState.idle: AudioProcessingState.idle,
              ProcessingState.loading: AudioProcessingState.loading,
              ProcessingState.buffering: AudioProcessingState.buffering,
              ProcessingState.ready: AudioProcessingState.ready,
              ProcessingState.completed: AudioProcessingState.completed,
            }[_p.processingState]!,
      playing: playing,
      updatePosition: _p.position,
      bufferedPosition: _p.bufferedPosition,
      speed: _p.speed,
    ));
  }

  /// Updates the notification title/artwork when a new song starts.
  void setItem(MediaItem item) => mediaItem.add(item);

  @override
  Future<void> play() => _p.play();

  @override
  Future<void> pause() => _p.pause();

  @override
  Future<void> seek(Duration position) => _p.seek(position);

  @override
  Future<void> skipToNext() async => _c.next();

  @override
  Future<void> skipToPrevious() async => _c.previous();

  @override
  Future<void> stop() async {
    await _p.stop();
    await super.stop();
  }

  /// Swiping the app away from recents also stops the music.
  @override
  Future<void> onTaskRemoved() => stop();
}

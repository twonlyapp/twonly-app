import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:video_player/video_player.dart';

/// Keeps the player of a chat audio message alive across widget rebuilds.
///
/// The message list recreates the state of all of its items whenever it scrolls
/// to a new position (sending a message does that), so a controller owned by
/// the widget itself would be disposed and re-prepared in the middle of the
/// playback. Controllers are cached by file path here and are only released
/// once no widget uses them any more.
class AudioPlaybackService {
  AudioPlaybackService._();

  static final AudioPlaybackService instance = AudioPlaybackService._();

  static const _audioSession = MethodChannel('eu.twonly/audio_session');

  final Map<String, AudioPlayback> _playbacks = {};

  /// Waveforms of already released players so a re-created widget can draw the
  /// waveform right away instead of asking Rust again.
  final Map<String, Uint8List> _waveformCache = {};

  /// Returns the playback of the voice message [mediaId] stored at [path],
  /// preparing the player on first use.
  ///
  /// Every [attach] must be paired with a [detach].
  AudioPlayback attach(String path, {required String mediaId}) {
    final playback = _playbacks.putIfAbsent(
      path,
      () => AudioPlayback._(path, mediaId, _waveformCache[path]),
    );
    playback._refCount++;
    playback._prepare();
    return playback;
  }

  /// Releases the playback again once nothing uses it any more.
  void detach(AudioPlayback playback) {
    playback._refCount--;
    if (playback._refCount > 0) return;
    // A rebuilding message list detaches and attaches within the same frame,
    // so only release the player when it was not picked up again.
    Timer(const Duration(milliseconds: 500), () {
      if (playback._refCount > 0) return;
      if (_playbacks[playback.path] != playback) return;
      _playbacks.remove(playback.path);
      final waveform = playback.waveform;
      if (waveform != null) _waveformCache[playback.path] = waveform;
      unawaited(playback._dispose());
    });
  }

  /// Starts [playback] and pauses any other audio message.
  Future<void> play(AudioPlayback playback) async {
    for (final other in _playbacks.values) {
      if (other == playback) continue;
      if (other.isPlaying) await other.controller.pause();
    }
    await _activatePlaybackSession();
    await playback.controller.play();
  }

  /// Lets the message play while the iPhone is in silent mode.
  Future<void> _activatePlaybackSession() async {
    if (!Platform.isIOS) return;
    try {
      await _audioSession.invokeMethod<void>('activatePlayback');
    } catch (e) {
      Log.error('Could not activate the audio session: $e');
    }
  }
}

class AudioPlayback {
  AudioPlayback._(this.path, this.mediaId, this.waveform)
    : controller = VideoPlayerController.file(File(path));

  final String path;
  final String mediaId;
  final VideoPlayerController controller;

  /// The bars Rust extracted, 0 to 255 each; null until they are loaded.
  Uint8List? waveform;

  /// Playback speed, kept here so it survives a rebuild of the widget.
  double rate = 1;

  int _refCount = 0;

  /// Completes with true once the player can start, false if that failed.
  Future<bool>? _preparing;

  Future<void>? _loadingWaveform;

  bool get isPlaying => controller.value.isPlaying;

  /// Resolves once the player is prepared and can start.
  Future<void> get prepared => _preparing ?? Future<void>.value();

  /// Resolves once the waveform is loaded (or could not be).
  Future<void> get waveformLoaded => _loadingWaveform ?? Future<void>.value();

  Future<void> setRate(double newRate) async {
    rate = newRate;
    await controller.setPlaybackSpeed(newRate);
  }

  void _prepare() {
    _preparing ??= _initialize();
    // Independent of the player: Rust usually extracted it right after the
    // download, otherwise it does so now.
    _loadingWaveform ??= _loadWaveform();
  }

  Future<bool> _initialize() async {
    final stopwatch = Stopwatch()..start();
    try {
      await controller.initialize();
      Log.info('Audio player prepared in ${stopwatch.elapsedMilliseconds}ms');
      return true;
    } catch (e) {
      Log.error('Could not prepare the audio player for $path: $e');
      return false;
    }
  }

  Future<void> _loadWaveform() async {
    if (waveform != null) return;
    try {
      waveform = await RustApi.loadAudioWaveform(mediaId: mediaId);
      final loaded = waveform;
      if (loaded != null) {
        AudioPlaybackService.instance._waveformCache[path] = loaded;
      }
    } catch (e) {
      Log.error('Could not load the audio waveform of $mediaId: $e');
    }
  }

  Future<void> _dispose() async {
    // Disposing while the platform player is still being created would leak
    // the native player.
    await _preparing;
    await controller.dispose();
  }
}

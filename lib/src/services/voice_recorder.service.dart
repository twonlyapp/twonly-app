import 'package:flutter/services.dart';

/// Records voice messages through the platform recorder (`MediaRecorder` on
/// Android, `AVAudioRecorder` on iOS) as AAC in an m4a container.
class VoiceRecorder {
  static const _channel = MethodChannel('eu.twonly/voice_recorder');

  /// Starts recording into [path], replacing a recording that still runs.
  Future<void> start(String path) =>
      _channel.invokeMethod<void>('start', {'path': path});

  /// Finishes the file and returns its path, or null when nothing was
  /// recorded (for example when it was stopped right after it started).
  Future<String?> stop() => _channel.invokeMethod<String>('stop');
}

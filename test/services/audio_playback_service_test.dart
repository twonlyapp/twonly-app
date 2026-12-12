import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/src/services/audio_playback.service.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _WaveformApi implements RustLibApi {
  final requests = <String>[];

  /// While set, extracting a waveform waits for it to complete.
  Completer<void>? extraction;

  @override
  Future<Uint8List?> crateBridgeApiRustApiLoadAudioWaveform({
    required String mediaId,
  }) async {
    requests.add(mediaId);
    await extraction?.future;
    return Uint8List.fromList([10, 255, 40]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Players extends VideoPlayerPlatform {
  final calls = <String>[];
  final _events = <int, StreamController<VideoEvent>>{};
  final _created = <int, Completer<void>>{};
  var _nextId = 0;

  /// While set, creating a native player waits for it to complete.
  Completer<void>? creation;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    _events[id] = StreamController<VideoEvent>();
    _created[id] = Completer<void>();
    await creation?.future;
    calls.add('create $id');
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final events = _events[playerId]!;
    // The platform reports the duration once the file is opened.
    scheduleMicrotask(
      () => events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 3),
          size: Size.zero,
        ),
      ),
    );
    return events.stream;
  }

  void playingChanged(int playerId, {required bool isPlaying}) =>
      _events[playerId]!.add(
        VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: isPlaying,
        ),
      );

  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose $playerId');
    await _events.remove(playerId)?.close();
  }

  @override
  Future<void> play(int playerId) async {
    calls.add('play $playerId');
    playingChanged(playerId, isPlaying: true);
  }

  @override
  Future<void> pause(int playerId) async {
    calls.add('pause $playerId');
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _WaveformApi();
  late VideoPlayerPlatform previous;
  late _Players players;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    api.requests.clear();
    previous = VideoPlayerPlatform.instance;
    players = _Players();
    VideoPlayerPlatform.instance = players;
  });
  tearDown(() => VideoPlayerPlatform.instance = previous);

  testWidgets('the player is ready without waiting for the waveform', (
    tester,
  ) async {
    api.extraction = Completer<void>();
    final playback = AudioPlaybackService.instance.attach(
      '/slow-waveform.m4a',
      mediaId: 'slow',
    );
    await tester.runAsync(() => playback.prepared);

    expect(playback.controller.value.isInitialized, isTrue);
    expect(playback.controller.value.duration, const Duration(seconds: 3));
    expect(playback.waveform, isNull);

    api.extraction!.complete();
    api.extraction = null;
    await tester.runAsync(() => playback.waveformLoaded);
    expect(playback.waveform, [10, 255, 40]);

    AudioPlaybackService.instance.detach(playback);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  });

  testWidgets('a released waveform is reused instead of loaded again', (
    tester,
  ) async {
    var playback = AudioPlaybackService.instance.attach(
      '/cached.m4a',
      mediaId: 'cached',
    );
    await tester.runAsync(() => playback.waveformLoaded);
    expect(playback.waveform, [10, 255, 40]);

    AudioPlaybackService.instance.detach(playback);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    playback = AudioPlaybackService.instance.attach(
      '/cached.m4a',
      mediaId: 'cached',
    );
    expect(playback.waveform, [10, 255, 40]);
    await tester.runAsync(() => playback.waveformLoaded);
    expect(api.requests, ['cached']);

    AudioPlaybackService.instance.detach(playback);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  });

  testWidgets('detaching during creation waits before releasing the player', (
    tester,
  ) async {
    players.creation = Completer<void>();
    final playback = AudioPlaybackService.instance.attach(
      '/pending-creation.m4a',
      mediaId: 'pending',
    );
    AudioPlaybackService.instance.detach(playback);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(players.calls, isEmpty);

    players.creation!.complete();
    await tester.runAsync(() => playback.prepared);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(players.calls.first, 'create 0');
    expect(players.calls.last, 'dispose 0');
  });

  testWidgets('starting a message pauses the one that is playing', (
    tester,
  ) async {
    final first = AudioPlaybackService.instance.attach(
      '/first.m4a',
      mediaId: 'first',
    );
    final second = AudioPlaybackService.instance.attach(
      '/second.m4a',
      mediaId: 'second',
    );
    await tester.runAsync(() => Future.wait([first.prepared, second.prepared]));

    await tester.runAsync(() => AudioPlaybackService.instance.play(first));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(first.isPlaying, isTrue);

    await tester.runAsync(() => AudioPlaybackService.instance.play(second));
    expect(players.calls, containsAllInOrder(['play 0', 'pause 0', 'play 1']));

    AudioPlaybackService.instance
      ..detach(first)
      ..detach(second);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  });
}

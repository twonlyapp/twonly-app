// Measures the swipe from the camera to the chat list on a real device, with
// the account from docs/perf. Wipes all app data on the device it runs on.
//
// Run it through scripts/chat_list_perf.sh: it builds in profile mode, keeps
// the phone offline and swipes with `adb shell input swipe` once the test
// prints "PERF ready", so the touches take the same path as a finger's.
// The test only watches: pointer events, frame timings, and a timeline of
// the last swipe to the chats.
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/app.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/main.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/providers/connection.provider.dart';
import 'package:twonly/src/providers/image_editor.provider.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/visual/views/home.view.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_reminder_sheet.comp.dart';

import '../docs/screenshots/app/offline.dart';
import 'perf/chat_list_scenario.dart';

const _seed = bool.fromEnvironment('PERF_SEED', defaultValue: true);

/// Swipes to the chats the host makes; each one is followed by one back.
const _cycles = int.fromEnvironment('PERF_CYCLES', defaultValue: 10);
const _trace = bool.fromEnvironment('PERF_TRACE', defaultValue: true);

/// Adds every widget build to the timeline; slows the frames down, so only
/// for finding out what builds, not for timing.
const _profileBuilds = bool.fromEnvironment('PERF_PROFILE_BUILDS');

/// Traces the first swipe to the chats instead of the last one.
const _traceCold = bool.fromEnvironment('PERF_TRACE_COLD');

/// The phone is offline on purpose; the avatar would show the red ring.
class _AlwaysConnected extends CustomChangeProvider {
  @override
  bool get isConnected => true;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive
    // Touches from adb reach the app, as on a normal launch.
    ..shouldPropagateDevicePointerEvents = true;

  testWidgets(
    'camera to chat list swipe',
    timeout: const Timeout(Duration(minutes: 15)),
    // On by default in tests, but only accessibility services turn it on
    // for users: it cost about 7 ms in every frame of the swipe.
    semanticsEnabled: false,
    (tester) async {
      // A late image or overflow must not end the benchmark; the log shows
      // it. debugPrint is swallowed by this binding, print is not.
      FlutterError.onError = (details) => _log(
        'FlutterError: ${details.exceptionAsString()}\n'
        '${details.stack.toString().split('\n').take(12).join('\n')}',
      );
      debugProfileBuildsEnabled = _profileBuilds;
      final httpOverrides = HttpOverrides.current;
      final recorder = _Recorder()..start();
      final results = <Map<String, Object?>>[];
      (binding.reportData ??= {})['swipes'] = results;
      try {
        keepRustOffline();
        HttpOverrides.global = LoopbackOnlyHttpOverrides();
        await AppEnvironment.init();
        if (await twonlyMinimumInitialization()) {
          throw StateError('The app storage could not be opened.');
        }
        await RustApi.setNetworkAvailable(available: false);
        if (_seed) {
          await ChatListScenario(
            assetDir: '${AppEnvironment.cacheDir}/perf_assets',
          ).seed();
        }

        Intl.defaultLocale = 'de';
        BackupReminderPresenter.skipThisSession();
        routerProvider.go(Routes.home);
        final settings = SettingsChangeProvider()..loadSettings();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<SettingsChangeProvider>.value(
                value: settings,
              ),
              ChangeNotifierProvider<CustomChangeProvider>(
                create: (_) => _AlwaysConnected(),
              ),
              ChangeNotifierProvider(create: (_) => ImageEditorProvider()),
              ChangeNotifierProvider(create: (_) => PurchasesProvider()),
            ],
            child: const App(storageError: false, recoveryPossible: false),
          ),
        );
        // The app opens on the camera (startWithCameraOpen); give the camera
        // and the startup work time to finish, as a user would.
        await _idle(const Duration(seconds: 8));
        HomeViewState.streamHomeViewPageIndex.add(1);
        await _idle(const Duration(seconds: 3));

        _log('PERF ready');
        const swipes = _cycles * 2 + 1;
        final deadline = DateTime.now().add(
          const Duration(seconds: 30 + swipes * 6),
        );
        // The last swipe to the chats is traced: from just after the swipe
        // back to the camera before it. With PERF_TRACE_COLD the first one
        // is, from the ready point on.
        const tracedSwipe = _traceCold ? 1 : swipes;
        while (recorder.swipes.length < tracedSwipe - 1 &&
            DateTime.now().isBefore(deadline)) {
          await _idle(const Duration(milliseconds: 100));
        }
        if (!_traceCold) await _idle(const Duration(milliseconds: 1500));
        Future<void> lastSwipe() async {
          while (recorder.swipes.length < tracedSwipe &&
              DateTime.now().isBefore(deadline)) {
            await _idle(const Duration(milliseconds: 50));
          }
          await _idle(const Duration(milliseconds: 2800));
        }

        if (_trace) {
          try {
            // Without the chatty API and Isolate streams the whole swipe fits
            // in the timeline buffer.
            await binding.traceAction(
              lastSwipe,
              streams: const ['Dart', 'Embedder', 'GC'],
            );
          } on Object catch (error) {
            _log('PERF no timeline: $error');
            await lastSwipe();
          }
        } else {
          await lastSwipe();
        }
        while (recorder.swipes.length < swipes &&
            DateTime.now().isBefore(deadline)) {
          await _idle(const Duration(milliseconds: 100));
        }
        await _idle(const Duration(milliseconds: 2800));
        // The engine hands frame timings over in batches.
        await _idle(const Duration(seconds: 1));

        var toChats = 0;
        for (final swipe in recorder.swipes) {
          if (!swipe.toChats) continue;
          final result = recorder.summarize(
            toChats == 0 ? 'cold' : 'warm_$toChats',
            swipe,
          );
          toChats++;
          results.add(result);
          _log('PERF ${_format(result)}');
        }
        _log('PERF swipes seen: ${recorder.swipes.length} of $swipes');
      } catch (error, stackTrace) {
        _log('PERF failed: $error\n$stackTrace');
        rethrow;
      } finally {
        recorder.stop();
        HttpOverrides.global = httpOverrides;
      }
    },
  );
}

// ignore: avoid_print
void _log(String message) => print(message);

/// Waits without pumping: frames come only when the app asks for them.
Future<void> _idle(Duration duration) => Future<void>.delayed(duration);

String _format(Map<String, Object?> r) =>
    '${r['name']}: inputLagMax=${r['inputLagMaxMs']}ms '
    'firstFrame=${r['firstFrameMs']}ms | swipe frames=${r['swipeFrames']} '
    'maxGap=${r['swipeMaxGapMs']}ms@${r['swipeMaxGapAtMs']} '
    'worstBuild=${r['swipeWorstBuildMs']}ms '
    'worstRaster=${r['swipeWorstRasterMs']}ms janky=${r['swipeJanky']} | '
    'after frames=${r['afterFrames']} maxGap=${r['afterMaxGapMs']}ms '
    'worstBuild=${r['afterWorstBuildMs']}ms '
    'worstRaster=${r['afterWorstRasterMs']}ms janky=${r['afterJanky']} '
    'buildSum=${r['afterBuildSumMs']}ms';

class _Swipe {
  _Swipe(this.downMicros, this.downX) : lastX = downX;

  /// When the finger went down, on the clock frame timings use.
  final int downMicros;
  final double downX;
  double lastX;

  /// How long pointer events waited before the app handled them.
  final List<double> inputLagMs = [];

  bool get toChats => lastX > downX;
}

class _Recorder {
  final List<FrameTiming> _frames = [];
  final List<_Swipe> swipes = [];

  void _onTimings(List<FrameTiming> timings) => _frames.addAll(timings);

  void _onPointer(PointerEvent event) {
    final now = Timeline.now;
    final at = event.timeStamp.inMicroseconds;
    if (event is PointerDownEvent) {
      swipes.add(_Swipe(at, event.position.dx));
    }
    final swipe = swipes.lastOrNull;
    if (swipe == null) return;
    swipe
      ..lastX = event.position.dx
      ..inputLagMs.add((now - at) / 1000);
  }

  void start() {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void stop() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }

  /// The swipe is the first 800 ms from the touch (the finger and the page
  /// settling); "after" is what the list does in the 2 s once it arrived.
  Map<String, Object?> summarize(String name, _Swipe swipe) {
    int vsync(FrameTiming f) =>
        f.timestampInMicroseconds(FramePhase.vsyncStart);
    final start = swipe.downMicros;
    final swipeEnd = start + 800000;
    final end = start + 2800000;
    final inWindow =
        _frames.where((f) => vsync(f) >= start && vsync(f) <= end).toList()
          ..sort((a, b) => vsync(a).compareTo(vsync(b)));
    final during = inWindow.where((f) => vsync(f) < swipeEnd).toList();
    final after = inWindow.where((f) => vsync(f) >= swipeEnd).toList();

    double ms(Duration d) => d.inMicroseconds / 1000;
    double round(double v) => (v * 10).round() / 10;
    double worst(List<FrameTiming> list, Duration Function(FrameTiming) of) =>
        round(list.isEmpty ? 0 : list.map((f) => ms(of(f))).reduce(max));
    int janky(List<FrameTiming> list) =>
        list.where((f) => ms(f.totalSpan) > 16.7).length;
    (double, double) maxGap(List<FrameTiming> list) {
      var gap = 0.0;
      var at = 0.0;
      for (var i = 1; i < list.length; i++) {
        final g = (vsync(list[i]) - vsync(list[i - 1])) / 1000;
        if (g > gap) {
          gap = g;
          at = (vsync(list[i - 1]) - start) / 1000;
        }
      }
      return (round(gap), round(at));
    }

    final (swipeGap, swipeGapAt) = maxGap(during);
    final (afterGap, _) = maxGap(after);
    return {
      'name': name,
      'inputLagMaxMs': round(swipe.inputLagMs.fold(0, max)),
      'inputLagMs': [for (final lag in swipe.inputLagMs) round(lag)],
      'firstFrameMs': during.isEmpty
          ? null
          : round((vsync(during.first) - start) / 1000),
      'swipeFrames': during.length,
      'swipeMaxGapMs': swipeGap,
      'swipeMaxGapAtMs': swipeGapAt,
      'swipeWorstBuildMs': worst(during, (f) => f.buildDuration),
      'swipeWorstRasterMs': worst(during, (f) => f.rasterDuration),
      'swipeJanky': janky(during),
      'swipeFramesAtMs': [
        for (final f in during) round((vsync(f) - start) / 1000),
      ],
      'swipeBuildMs': [for (final f in during) round(ms(f.buildDuration))],
      'swipeRasterMs': [for (final f in during) round(ms(f.rasterDuration))],
      'afterFrames': after.length,
      'afterMaxGapMs': afterGap,
      'afterWorstBuildMs': worst(after, (f) => f.buildDuration),
      'afterWorstRasterMs': worst(after, (f) => f.rasterDuration),
      'afterJanky': janky(after),
      'afterBuildSumMs': round(
        after.fold<double>(0, (sum, f) => sum + ms(f.buildDuration)),
      ),
      'afterFramesAtMs': [
        for (final f in after) round((vsync(f) - start) / 1000),
      ],
      'afterBuildMs': [for (final f in after) round(ms(f.buildDuration))],
      'afterRasterMs': [for (final f in after) round(ms(f.rasterDuration))],
    };
  }
}

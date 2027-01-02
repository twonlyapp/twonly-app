import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:twonly/app.dart';
import 'package:twonly/core/bridge.dart' as bridge;
import 'package:twonly/core/bridge/wrapper/app_database.dart';
import 'package:twonly/core/bridge/wrapper/key_manager.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/callbacks/callbacks.dart';
import 'package:twonly/src/providers/connection.provider.dart';
import 'package:twonly/src/providers/image_editor.provider.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/backup.service.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/chat_design.service.dart';
import 'package:twonly/src/services/home_widget.service.dart';
import 'package:twonly/src/services/live_location.service.dart';
import 'package:twonly/src/services/location_metadata.service.dart';
import 'package:twonly/src/services/memories/memories.service.dart';
import 'package:twonly/src/services/migrations.service.dart';
import 'package:twonly/src/services/notifications/fcm.notifications.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/services/notifications/setup.notifications.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/webxdc/webxdc.service.dart';
import 'package:twonly/src/services/webxdc/webxdc_host.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/mutex.dart';
import 'package:twonly/src/utils/startup_guard.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/webxdc_app_icon.comp.dart';

final _initMutex = Mutex();

/// What startup is waiting on. The watchdog in [_startup] reports it when
/// startup stalls, because the splash gives no other hint.
String _startupStep = 'not started';

/// This function is used to initialize the absolute minimum so it
/// can also be used by the backend without the UI was loaded.
Future<bool> twonlyMinimumInitialization() async {
  Log.info('twonlyMinimumInitialization: called');
  _startupStep = 'init mutex';
  final hasStorageError = await _initMutex.protect(() async {
    Log.info('twonlyMinimumInitialization started');
    setupLocator();

    _startupStep = 'RustLib.init';
    await RustLib.init();
    // A process a push already started has app.log open. Write there now
    // rather than buffering until Rust initialization returns, so a hang
    // below still leaves its records in the log.
    Log.openRustSinkEarly(AppEnvironment.supportDir);

    _startupStep = 'initFlutterCallbacksForRust';
    await initFlutterCallbacksForRust();

    try {
      _startupStep = 'initializeTwonlyFlutter';
      await bridge.initializeTwonlyFlutter(
        config: bridge.InitConfig(
          databaseDir: AppEnvironment.supportDir,
          dataDir: AppEnvironment.supportDir,
        ),
      );
      Log.enableRustSink();
      _startupStep = 'legacy database import';
      if (!await RustAppDatabase.legacyImportComplete()) {
        await RustAppDatabase.migrateLegacyDatabase();
      }
    } catch (e) {
      // Tracing is initialized before the rest of the Rust context, so even
      // failed initialization can persist the buffered startup diagnostics.
      Log.enableRustSink();
      Log.error(e);
      return true;
    }
    Log.info('twonlyMinimumInitialization: finished');
    return false;
  });
  return hasStorageError;
}

/// What the UI needs to know before it can pick a route.
class StartupResult {
  const StartupResult({
    required this.storageError,
    required this.recoveryPossible,
  });
  final bool storageError;
  final bool recoveryPossible;
}

void main() {
  SentryWidgetsFlutterBinding.ensureInitialized();
  // Listen from the first line on. Records before AppEnvironment.init were
  // otherwise dropped, which hid where a stalled startup was waiting.
  Log.init();
  // Fits the screen-size images the media viewers decode ahead next to the
  // thumbnails. The default 100 MB held only about eight of them.
  PaintingBinding.instance.imageCache.maximumSizeBytes = viewerImageCacheBytes;
  // TextureView lets Flutter clip map previews and animate map routes.
  MapLibreMap.useHybridComposition = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['Avatar Maker compatibility'],
      await rootBundle.loadString('assets/licenses/avatar_maker.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['Figtree'],
      await rootBundle.loadString('assets/licenses/figtree.txt'),
    );
    yield LicenseEntryWithLineBreaks(
      ['MediaPipe face models'],
      await rootBundle.loadString('assets/licenses/mediapipe.txt'),
    );
  });
  if (Platform.isAndroid) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(
        ['Noto Color Emoji'],
        await rootBundle.loadString('assets/licenses/noto_emoji.txt'),
      );
      yield LicenseEntryWithLineBreaks(
        ['U²-Net-P'],
        await rootBundle.loadString('assets/licenses/u2net.txt'),
      );
    });
  }

  // `App` used to set this as it mounted, which was at the same moment the
  // engine started. It now mounts only once startup finishes, and the API can
  // authenticate before that — `ApiService.onAuthenticated` skips its
  // foreground work while this is true, so it has to be correct from the start.
  AppState.isAppInBackground = false;

  // Registering the services is a few map insertions and needs nothing from
  // storage, but it has to happen before the settings provider can read the
  // user's theme.
  setupLocator();
  final settingsController = SettingsChangeProvider()..loadSettings();

  // A platform call that nothing below depends on.
  unawaited(
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
  );

  // Storage, Rust, Firebase and the network are all reached from `_startup`,
  // and the app renders a splash until it completes. Nothing here is awaited,
  // so the first frame is drawn while that work is still running instead of
  // after it — the native splash used to stay up for the whole chain.
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => settingsController),
        ChangeNotifierProvider(create: (_) => CustomChangeProvider()),
        ChangeNotifierProvider(create: (_) => ImageEditorProvider()),
        ChangeNotifierProvider(create: (_) => PurchasesProvider()),
      ],
      child: TwonlyBootstrap(startup: _startup(settingsController)),
    ),
  );
}

/// Everything the app cannot run without, off the first-frame path.
///
/// Never completes with an error: a failure here has to reach the UI as a
/// storage error, because a rejected future would leave the splash up forever.
Future<StartupResult> _startup(SettingsChangeProvider settings) async {
  final stopwatch = Stopwatch()..start();
  final watchdog = _startStartupWatchdog(stopwatch);
  try {
    _startupStep = 'AppEnvironment.init';
    await AppEnvironment.init();

    // Preload available cameras in the background to speed up camera tab startup
    unawaited(
      availableCameras().then((cameras) {
        AppEnvironment.cameras = cameras;
      }),
    );
    unawaited(StartupGuard.markAppStartup());

    // Firebase and the local notification plugin are platform-side setup that
    // touches neither storage nor Rust, so they run alongside the Rust
    // initialization rather than queueing behind it. Both are awaited before
    // this returns, because the home view subscribes to them as it mounts.
    // Failing to set up notifications must not stop the rest of the app.
    final firebaseInitialization = FcmNotificationService.initStartup();
    final notificationSetup =
        Future.wait<void>([
          firebaseInitialization,
          setupPushNotification(),
        ]).timeout(const Duration(seconds: 5)).then((_) {}).catchError((
          Object error,
          StackTrace stackTrace,
        ) {
          Log.error(
            'Notification setup failed',
            error: error,
            stackTrace: stackTrace,
          );
        });

    var storageError = await twonlyMinimumInitialization();

    var userExists = false;
    var recoveryPossible = false;

    if (!storageError) {
      try {
        _startupStep = 'userService.tryInit';
        userExists = await userService.tryInit();
        if (userExists &&
            userService.currentUser.startWithCameraOpen &&
            // Behind the screen lock the camera page is not built.
            !userService.currentUser.screenLockEnabled) {
          // Opens the camera alongside the rest of the startup, so it is
          // ready when the camera page is built.
          MainCameraController.prewarmCamera(
            highResolutionStills:
                Platform.isAndroid && hqImagesEnabled(userService.currentUser),
          );
        }
        if (userExists) LocationMetadataService.initialize();
        if (userExists) unawaited(LiveLocationService.restore());
      } catch (e) {
        Log.error('Failed to initialize user session due to storage error: $e');
        storageError = true;
      }
    }

    if (!userExists && !storageError) {
      try {
        _startupStep = 'RustKeyManager.getUserId';
        final userId = await RustKeyManager.getUserId();
        if (userId != null) {
          recoveryPossible = true;
        }
      } catch (e) {
        Log.error('Could not check KeyManager userId for iOS recovery: $e');
      }
    }

    Log.info('User loaded.');

    _startupStep = 'notification setup';
    await notificationSetup;
    NativeNotificationService.init();
    // Claims the channel before a game opens or the startup warm-up runs.
    WebxdcHost.initialize();

    // The theme was read before the user was known, so re-read it now that it
    // is. Repainting the splash costs nothing; the app UI is built after this.
    settings.loadSettings();

    if (userExists) {
      // If platform setup exceeds the splash budget, finish token setup when
      // Firebase becomes ready rather than trying once before it exists.
      unawaited(
        firebaseInitialization
            .then((_) => FcmNotificationService.initAfterUserLoaded())
            .catchError((Object error, StackTrace stackTrace) {
              Log.error(
                'Could not initialize notification tokens',
                error: error,
                stackTrace: stackTrace,
              );
            }),
      );

      // Data migrations have to finish before any screen reads the database.
      _startupStep = 'runMigrations';
      await runMigrations();

      // Heavy background work waits for the app to settle rather than
      // competing with the first frames of the real UI.
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 1),
        ).then((_) => postStartupTasks()),
      );
    }

    unawaited(apiService.listenToNetworkChanges());

    stopwatch.stop();
    Log.info('Startup finished after ${stopwatch.elapsed}.');

    return StartupResult(
      storageError: storageError,
      recoveryPossible: recoveryPossible,
    );
  } catch (error, stackTrace) {
    Log.error('Startup failed', error: error, stackTrace: stackTrace);
    return const StartupResult(storageError: true, recoveryPossible: false);
  } finally {
    watchdog.cancel();
    _startupStep = 'finished';
  }
}

/// Startup normally takes well under a second. If it stalls, the user only
/// sees the splash, so record which step it is waiting on.
_StartupWatchdog _startStartupWatchdog(Stopwatch stopwatch) =>
    _StartupWatchdog(stopwatch);

/// Counts only the time the app is visible. iOS also launches the app ahead
/// of time in the background, and Rust then holds startup until the app comes
/// to the foreground: that wait is no stall, but counting it reported nearly
/// every prewarmed launch as one, some after half an hour.
class _StartupWatchdog {
  _StartupWatchdog(this._sinceLaunch) {
    _track(WidgetsBinding.instance.lifecycleState);
    _listener = AppLifecycleListener(onStateChange: _track);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _check());
  }

  static const _interval = Duration(seconds: 5);
  static const _maxReports = 12;

  final Stopwatch _sinceLaunch;
  final Stopwatch _visible = Stopwatch();
  late final AppLifecycleListener _listener;
  late final Timer _timer;
  AppLifecycleState? _state;
  var _reports = 0;
  var _cancelled = false;

  void _track(AppLifecycleState? state) {
    _state = state;
    // Before the platform reports a state, assume the user can see the app,
    // so a stall at that point is still reported.
    if (state == null || state == AppLifecycleState.resumed) {
      _visible.start();
    } else {
      _visible.stop();
    }
  }

  void _check() {
    if (_visible.elapsed < _interval * (_reports + 1)) return;
    _reports++;
    final message =
        'Startup still waiting after ${_visible.elapsed.inSeconds}s visible '
        '(${_sinceLaunch.elapsed.inSeconds}s since launch) '
        'on step: $_startupStep';
    // Records before Rust initialization may only be buffered. The console
    // reaches logcat even then; debug builds already print every record.
    if (kReleaseMode) {
      // ignore: avoid_print
      print(message);
    }
    if (_reports == 1) {
      Log.error(
        'Startup stalled',
        diagnostics: {
          'step': _startupStep,
          'visible_ms': _visible.elapsedMilliseconds,
          'elapsed_ms': _sinceLaunch.elapsedMilliseconds,
          'lifecycle': _state?.name ?? 'unknown',
        },
      );
    } else {
      Log.warn(message);
    }
    if (_reports >= _maxReports) cancel();
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _timer.cancel();
    _listener.dispose();
  }
}

/// Shows the splash until [startup] resolves, then hands over to [App].
class TwonlyBootstrap extends StatelessWidget {
  const TwonlyBootstrap({required this.startup, super.key});

  final Future<StartupResult> startup;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<StartupResult>(
      future: startup,
      builder: (context, snapshot) {
        final result = snapshot.data;
        if (result == null) return const _SplashView();
        return App(
          storageError: result.storageError,
          recoveryPossible: result.recoveryPossible,
        );
      },
    );
  }
}

/// The first frame. Painted in the same color as the Android launch theme's
/// `windowSplashScreenBackground` and the iOS launch screen, so handing over
/// from the OS splash is not visible.
class _SplashView extends StatelessWidget {
  const _SplashView();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'twonly',
      home: ColoredBox(
        color: defaultPrimaryColor,
        child: SizedBox.expand(),
      ),
    );
  }
}

Future<void> postStartupTasks() async {
  Log.info('Post startup started.');
  unawaited(WebxdcHost.warmUpForRecentGames());
  unawaited(WebxdcService.preloadApps().then(precacheWebxdcAppIcons));
  unawaited(WebxdcService.clearDeletedOrigins());
  unawaited(MemoriesService.prewarmCache());

  unawaited(HomeWidgetService.pruneSupersededMedia());
  unawaited(HomeWidgetService.syncPermissions());

  unawaited(newsService.init());
  unawaited(BackupService.checkStartupBackupFallback());
  unawaited(BackupService.requestMediaLostInRestore());
  unawaited(ChatDesignService.removeUnusedImages());
  unawaited(CacheCleanupService.removeLeftovers());
}

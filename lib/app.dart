import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_sharing_intent/model/sharing_file.dart' show SharedFile;
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/keyvalue.keys.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/json/onboarding_state.model.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/backup.service.dart';
import 'package:twonly/src/services/home_widget.service.dart';
import 'package:twonly/src/services/intent/links.intent.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/keyvalue.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/pow.dart';
import 'package:twonly/src/utils/storage.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/components/app_outdated.comp.dart';
import 'package:twonly/src/visual/components/mailbox_sync.comp.dart';
import 'package:twonly/src/visual/components/memory_import_progress.comp.dart';
import 'package:twonly/src/visual/themes/dark.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/critical_error.view.dart';
import 'package:twonly/src/visual/views/home.view.dart';
import 'package:twonly/src/visual/views/onboarding/onboarding.view.dart';
import 'package:twonly/src/visual/views/onboarding/register.view.dart';
import 'package:twonly/src/visual/views/onboarding/setup.view.dart';
import 'package:twonly/src/visual/views/recovery_from_secure_storage.view.dart';
import 'package:twonly/src/visual/views/unlock_twonly.view.dart';

class App extends StatefulWidget {
  const App({
    required this.storageError,
    required this.recoveryPossible,
    super.key,
  });
  final bool storageError;
  final bool recoveryPossible;
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  StreamSubscription<Uri>? _widgetLinkSub;

  @override
  void initState() {
    super.initState();
    AppState.isAppInBackground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    unawaited(NativeNotificationService.clearBadge());
    // This stays subscribed on routes that do not contain a home view, such
    // as settings. The home view consumes the sender after navigation/unlock.
    _widgetLinkSub = AppLinks().uriLinkStream.listen((uri) {
      if (!HomeWidgetService.handleLink(uri)) return;
      if (widget.storageError || widget.recoveryPossible) return;
      if (!HomeWidgetService.hasTapListener) routerProvider.go(Routes.chats);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      AppState.isAppInBackground = false;
      unawaited(_resumeDatabaseServices());
    } else if (state == AppLifecycleState.paused) {
      AppState.isAppInBackground = true;
      unawaited(
        apiService.setBackground(true),
      );
    } else if (state == AppLifecycleState.detached) {
      AppState.isAppInBackground = true;
      unawaited(apiService.setBackground(true));
    }
  }

  Future<void> _resumeDatabaseServices() async {
    // Native resume reopens both pools and rebinds Signal before any
    // snapshot, widget or expiry query is allowed to run.
    await apiService.setBackground(false);
    if (AppState.isAppInBackground) return;
    unawaited(BackupService.resumePendingBackup());
    refreshDatabaseSubscriptions();
    unawaited(NativeNotificationService.clearBadge());
    if (userService.isUserCreated) {
      unawaited(UserService.retryPendingUpdates());
      unawaited(HomeWidgetService.pruneSupersededMedia());
      unawaited(HomeWidgetService.syncPermissions());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetLinkSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: context.read<SettingsChangeProvider>(),
      builder: (context, child) {
        const localizationsDelegates = [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ];

        final settings = context.watch<SettingsChangeProvider>();

        if (widget.storageError) {
          return MaterialApp(
            localizationsDelegates: localizationsDelegates,
            debugShowCheckedModeBanner: false,
            supportedLocales: supportedLocales,
            locale: settings.locale,
            title: 'twonly',
            theme: getLightTheme(settings.primaryColor),
            darkTheme: getDarkTheme(settings.primaryColor),
            themeMode: settings.themeMode,
            home: const CriticalErrorView(),
          );
        }

        if (widget.recoveryPossible) {
          return MaterialApp(
            localizationsDelegates: localizationsDelegates,
            debugShowCheckedModeBanner: false,
            supportedLocales: supportedLocales,
            locale: settings.locale,
            title: 'twonly',
            theme: getLightTheme(settings.primaryColor),
            darkTheme: getDarkTheme(settings.primaryColor),
            themeMode: settings.themeMode,
            home: const RecoveryView(),
          );
        }

        return MaterialApp.router(
          routerConfig: routerProvider,
          localizationsDelegates: localizationsDelegates,
          debugShowCheckedModeBanner: false,
          supportedLocales: supportedLocales,
          locale: settings.locale,
          title: 'twonly',
          theme: getLightTheme(settings.primaryColor),
          darkTheme: getDarkTheme(settings.primaryColor),
          themeMode: settings.themeMode,
          // Above the navigator, so a catch-up covers whichever screen is open
          // and the import bar sits above every screen.
          builder: (context, child) => Stack(
            children: [
              MemoryImportProgressBar(child: child),
              const MailboxSyncOverlay(),
            ],
          ),
        );
      },
    );
  }
}

class AppMainWidget extends StatefulWidget {
  const AppMainWidget({
    required this.initialPage,
    super.key,
  });
  final int initialPage;
  @override
  State<AppMainWidget> createState() => _AppMainWidgetState();
}

class _AppMainWidgetState extends State<AppMainWidget>
    with WidgetsBindingObserver {
  bool _isLoaded = false;
  bool _initializationFailed = false;
  bool _isTwonlyLocked = true;
  int _initializationAttempt = 0;
  bool _initializationDeferred = false;
  bool _preparingRegistration = false;
  late int _initialPage;

  StreamSubscription<Uri>? _deepLinkSub;
  StreamSubscription<List<SharedFile>>? _intentStreamSub;
  StreamSubscription<String>? _emailTokenSub;

  /// Fetched and solved in the background while onboarding is shown, so a
  /// missing connection does not hold up the first screen. Null proof means
  /// the prefetch failed; registration then asks the server itself.
  Future<PrefetchedProofOfWork>? _proofOfWork;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialPage = widget.initialPage;
    Log.info('AppWidgetState: initState started');
    initAsync();

    void handleShareLink(Uri uri) {
      HomeViewState.pendingSharedLink = uri;
      routerProvider.go(Routes.home);
      HomeViewState.streamHomeViewPageIndex.add(1);
      HomeViewState.streamSharedLink.add(uri);
    }

    Future<void> handleIncomingUrl(Uri uri) async {
      if (!mounted) return;
      Log.info('Handling incoming link: ${uri.scheme}://${uri.host}');
      if (!await handleIntentUrl(context, uri)) {
        if (uri.scheme.startsWith('http')) {
          handleShareLink(uri);
        }
      }
    }

    // Subscribe to all events (initial link and further)
    _deepLinkSub = AppLinks().uriLinkStream.listen(handleIncomingUrl);

    void handleShareMedia(String path, MediaType type) {
      HomeViewState.pendingSharedMedia = (path, type);
      routerProvider.go(Routes.home);
      HomeViewState.streamHomeViewPageIndex.add(0);
      HomeViewState.streamSharedMedia.add((path, type));
    }

    _intentStreamSub = initIntentStreams(
      context,
      handleIncomingUrl,
      handleShareMedia,
    );
  }

  bool get _isBackground => switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isBackground && !_isLoaded && !_initializationFailed) {
      // A foreground database read can wait until resume. Retire its UI
      // attempt so its ten-second timeout cannot become a startup error.
      _initializationAttempt++;
      _initializationDeferred = true;
    } else if (state == AppLifecycleState.resumed && _initializationDeferred) {
      unawaited(initAsync());
    }
  }

  bool _isCurrentAttempt(int attempt) =>
      mounted && attempt == _initializationAttempt;

  Future<void> initAsync() async {
    if (_isBackground) {
      _initializationDeferred = true;
      return;
    }
    _initializationDeferred = false;
    final attempt = ++_initializationAttempt;
    setState(() {
      _isLoaded = false;
      _initializationFailed = false;
    });
    Log.info('AppWidgetState: initAsync started');
    try {
      await _initializeRoute(attempt);
      if (!mounted || attempt != _initializationAttempt) return;
      setState(() => _isLoaded = true);
      Log.info('AppWidgetState: initAsync finished');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && attempt == _initializationAttempt) {
          Log.info('AppWidgetState: first loaded frame rendered');
        }
      });
    } catch (error, stackTrace) {
      if (!_isCurrentAttempt(attempt)) return;
      Log.error(
        'Could not initialize the app screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || attempt != _initializationAttempt) return;
      setState(() => _initializationFailed = true);
    }
  }

  Future<void> _initializeRoute(int attempt) async {
    if (userService.isUserCreated) {
      if (_initialPage != 0) {
        final count = await _readStartupValue(
          () => rust_contacts.countContacts(
            metric: db_contacts.ContactCount.all,
            transaction: currentDatabaseSession(),
          ),
          attempt,
        ).timeout(const Duration(seconds: 10));
        if (!_isCurrentAttempt(attempt)) return;
        if (count == 0) {
          _initialPage = 0;
        }
      }
      unawaited(() async {
        try {
          await FirebaseMessaging.instance.requestPermission();
        } catch (error) {
          Log.error(error);
        }
      }());
      if (_isTwonlyLocked) {
        // do not change in case twonly was already unlocked at some point
        _isTwonlyLocked = userService.currentUser.screenLockEnabled;
      }
    } else {
      final onboardingState = await _readStartupValue(
        () => KeyValueStore.getModel<OnboardingState>(
          KeyValueKeys.onboardingState,
        ),
        attempt,
      ).timeout(const Duration(seconds: 10));
      if (!_isCurrentAttempt(attempt)) return;
      // This means the user is in the onboarding screen, so start with the Proof of Work.

      // Only a hint for the register screen: without a connection the user
      // still gets onboarding, and the error shows when they try to register.
      _proofOfWork = _prefetchProofOfWork();

      if (onboardingState.openRegistration) {
        await KeyValueStore.delete(KeyValueKeys.onboardingState);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isCurrentAttempt(attempt)) _openRegistration();
        });
      } else if (onboardingState.openBackupRecovery) {
        await KeyValueStore.update<OnboardingState>(
          key: KeyValueKeys.onboardingState,
          update: (state) => state.openBackupRecovery = false,
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          routerProvider.push(Routes.settingsBackupRecovery);
        });
      } else if (onboardingState.hasStartedPasswordlessRecovery ||
          onboardingState.emailRecoveryRequested) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          routerProvider.push(Routes.recoverPasswordless);
        });
      }
    }
  }

  Future<void> _prepareRegistration() async {
    if (_preparingRegistration) return;
    _preparingRegistration = true;
    try {
      if (await _canRegisterInPlace()) {
        if (!mounted) return;
        _preparingRegistration = false;
        _openRegistration();
        return;
      }
      if (!mounted) return;
      await prepareNewAccountRegistration(
        notificationTitle: 'twonly',
        notificationBody: context.lang.registeringNewAccount,
      );
    } catch (error, stackTrace) {
      Log.error(
        'Could not prepare registration',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      _preparingRegistration = false;
      await showAlertDialog(context, 'Error', error.toString());
    }
  }

  /// A first start has nothing to erase, so the wipe and restart would only
  /// recreate the state this process already has. Recovery flows keep their
  /// progress in key-value files that Rust does not see, so any such file
  /// sends the user through the reset as before. `register` repeats the Rust
  /// check, so a race here can only fail the registration, never reuse data.
  static Future<bool> _canRegisterInPlace() async {
    if (await KeyValueStore.get(KeyValueKeys.onboardingState) != null ||
        await KeyValueStore.get(KeyValueKeys.backupRecoveryState) != null) {
      return false;
    }
    try {
      return await RustApi.canRegisterInPlace();
    } catch (error, stackTrace) {
      Log.warn('Could not check for local account data', error, stackTrace);
      return false;
    }
  }

  void _openRegistration() {
    context.navPush(
      Stack(
        children: [
          RegisterView(
            callbackOnSuccess: () {
              Navigator.of(context).popUntil((route) => route.isFirst);
              initAsync();
            },
            proofOfWork: _proofOfWork,
          ),
          const AppOutdatedComp(),
        ],
      ),
    );
  }

  static Future<PrefetchedProofOfWork> _prefetchProofOfWork() async {
    try {
      final proofResult = await rustApiResult(
        RustApi.getProofOfWork(),
      ).timeout(const Duration(seconds: 10));
      final proof = proofResult.value;
      if (proof == null) {
        return (
          proof: null,
          registrationDisabled:
              proofResult.error == ErrorCode.RegistrationDisabled,
        );
      }
      Log.info('Starting with proof of work calculation.');
      return (
        proof: await calculatePoW(proof.prefix, proof.difficulty),
        registrationDisabled: false,
      );
    } catch (error) {
      Log.warn('Proof of work prefetch failed: $error');
      return (proof: null, registrationDisabled: false);
    }
  }

  Future<T> _readStartupValue<T>(
    Future<T> Function() read,
    int attempt,
  ) async {
    for (var retry = 0; ; retry++) {
      try {
        return await read();
      } catch (error) {
        // Another process or SQLite writer can briefly hold the startup read
        // lock. Retry reads only, within the existing ten-second deadline.
        if (retry >= 2 ||
            !error.toString().contains('(code: 5) database is locked') ||
            !_isCurrentAttempt(attempt) ||
            _isBackground ||
            _initializationFailed) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 200 * (retry + 1)));
        if (!_isCurrentAttempt(attempt) ||
            _isBackground ||
            _initializationFailed) {
          rethrow;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initializationFailed) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.lang.recoverErrorUnknown,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: initAsync,
                  child: Text(context.lang.unlockTwonlyTryAgain),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (!_isLoaded) {
      // Continues the splash from `main.dart`, so the launch screen hands
      // straight over to the first real screen.
      return const ColoredBox(
        color: defaultPrimaryColor,
        child: SizedBox.expand(),
      );
    }

    late Widget child;

    if (userService.isUserCreated) {
      if (_isTwonlyLocked) {
        child = UnlockTwonlyView(
          callbackOnSuccess: () => setState(() {
            _isTwonlyLocked = false;
          }),
        );
      } else if (!userService.currentUser.skipSetupPages &&
          userService.currentUser.currentSetupPage != null) {
        // This will only be shown in case the user have not skipped
        child = SetupView(
          onUpdate: () => setState(() {
            // userService.currentUser has updated...
          }),
        );
      } else {
        child = HomeView(
          initialPage: _initialPage,
        );
      }
    } else {
      child = OnboardingView(
        onRegister: _prepareRegistration,
      );
    }

    return Stack(
      children: [
        child,
        const AppOutdatedComp(),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deepLinkSub?.cancel();
    _intentStreamSub?.cancel();
    _emailTokenSub?.cancel();
    super.dispose();
  }
}

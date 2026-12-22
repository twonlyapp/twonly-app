import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/services/home_widget.service.dart';
import 'package:twonly/src/services/intent/links.intent.dart';
import 'package:twonly/src/services/intent/share_intent.service.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/services/notifications/setup.notifications.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart';
import 'package:twonly/src/visual/components/release_notes.comp.dart';
import 'package:twonly/src/visual/components/store_review_prompt.comp.dart';
import 'package:twonly/src/visual/release_notes/release_notices.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_view.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor.view.dart';
import 'package:twonly/src/visual/views/chats/chat_list.view.dart';
import 'package:twonly/src/visual/views/memories/components/selection_menu.comp.dart';
import 'package:twonly/src/visual/views/memories/memories.view.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_reminder_sheet.comp.dart';
import 'package:twonly/src/visual/views/settings/backup/components/memories_backup_reminder_sheet.comp.dart';

class HomeView extends StatefulWidget {
  const HomeView({
    required this.initialPage,
    super.key,
  });
  final int initialPage;

  @override
  State<HomeView> createState() => HomeViewState();
}

class HomeViewState extends State<HomeView> with WidgetsBindingObserver {
  int _activePageIdx = 1;
  double _offsetRatio = 0;
  double _offsetFromOne = 0;

  /// [_offsetRatio] for the fades, which follow the swipe without rebuilding
  /// this view on every frame.
  final ValueNotifier<double> _offsetRatioNotifier = ValueNotifier(0);

  /// How much of the chat list shows, 1 on it and 0 from the camera on: the
  /// chat buttons by the bottom bar fade with it.
  final ValueNotifier<double> _chatsShownNotifier = ValueNotifier(0);

  /// The chat buttons are only offered once there is someone to write to.
  final ValueNotifier<bool> _hasContacts = ValueNotifier(false);
  StreamSubscription<int>? _contactsCountSub;
  bool _isBottomNavVisible = true;

  /// How far the memories have scrolled down without a scroll back up. The
  /// navigation bar only gives way once this passes
  /// [_bottomNavHideScrollDistance], so a small nudge or a jump of the list
  /// as it loads does not take it away.
  double _bottomNavScrolledDown = 0;
  static const double _bottomNavHideScrollDistance = 200;
  Timer? _disableCameraTimer;

  /// How many editors [_openEditor] has open over this view. A count, not a
  /// flag: a share closes an open editor and opens a new one, and the closed
  /// one reports back only after the new one is open.
  int _openEditors = 0;
  bool get _editorOpen => _openEditors > 0;

  /// Set once this view has opened a share, so a restored draft does not
  /// open on top of it.
  bool _openedShare = false;
  bool _startPreloading = false;
  bool _startupChecksComplete = false;
  bool _releaseNotesCheckScheduled = false;
  Timer? _storeReviewTimer;

  /// Reused across rebuilds of this view, which the camera and the bottom
  /// bar trigger too; a new instance would rebuild every chat row with it.
  /// Tells the chat list where the pages are without rebuilding it.
  final ValueNotifier<ChatListPresence> _chatListPresence = ValueNotifier(
    ChatListPresence.hidden,
  );
  late final ChatListView _chatListView = ChatListView(
    presence: _chatListPresence,
  );

  /// The selection open in the memories, shown in place of the navigation
  /// bar.
  final ValueNotifier<MemoriesSelection?> _memoriesSelection = ValueNotifier(
    null,
  );
  late final MemoriesView _memoriesView = MemoriesView(
    selection: _memoriesSelection,
  );

  /// Whether a selection is open in the memories. The pages hold still
  /// meanwhile, as the bar that switches them is replaced.
  bool _memoriesSelecting = false;

  /// The last selection shown, kept for the selection bar to fade out with.
  MemoriesSelection? _lastMemoriesSelection;

  final MainCameraController _mainCameraController = MainCameraController();
  late final PageController _homeViewPageController;

  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSub;
  StreamSubscription<int>? _homeViewPageIndexSub;
  StreamSubscription<NotificationResponse>? _selectNotificationSub;
  StreamSubscription<NativeNotificationTap>? _nativeNotificationSub;
  StreamSubscription<HomeWidgetTap>? _widgetTapSub;

  static final streamHomeViewPageIndex = StreamController<int>.broadcast();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    routerProvider.routerDelegate.addListener(_onRouteChanged);
    var initialPage = widget.initialPage;
    final pendingShare = ShareIntentService.pending;
    if (pendingShare is IncomingLink) {
      initialPage = 1;
    } else if (pendingShare is IncomingMedia) {
      initialPage = 0;
    } else if (initialPage == 1 &&
        !userService.currentUser.startWithCameraOpen) {
      initialPage = 0;
    }
    // A camera opened during startup is only for an app opening on it.
    if (initialPage != 1) unawaited(MainCameraController.dropPrewarmedCamera());
    _activePageIdx = initialPage;
    _offsetFromOne = 1.0 - initialPage;
    _offsetRatio = _offsetFromOne.abs();
    _offsetRatioNotifier.value = _offsetRatio;
    _chatsShownNotifier.value = _offsetFromOne.clamp(0.0, 1.0);
    _chatListPresence.value = _presenceFor(_offsetFromOne);
    _mainCameraController.qrScanningPaused = _offsetRatio != 0;
    _homeViewPageController = PageController(initialPage: initialPage);

    _contactsCountSub =
        watchRustDatabase(
          (control) => rust_contacts.watchContactsCount(
            metric: db_contacts.ContactCount.accepted,
            control: control,
          ),
        ).listen((count) {
          if (mounted) _hasContacts.value = count > 0;
        });

    _mainCameraController.setState = () {
      if (mounted) setState(() {});
    };
    _memoriesSelection.addListener(_onMemoriesSelectionChanged);
    _mainCameraController.pinchZoomActive.addListener(_onCameraPinchChanged);

    _homeViewPageIndexSub = streamHomeViewPageIndex.stream.listen((index) {
      if (_homeViewPageController.hasClients) {
        _homeViewPageController.jumpToPage(index);
      }
      _applyPageOffset(index.toDouble());
      if (index != 1) {
        unawaited(_mainCameraController.suspendCamera());
      }
      _scheduleReleaseNotesIfNeeded();
      _syncStoreReviewTimer();
    });

    _selectNotificationSub = selectNotificationStream.stream.listen((
      response,
    ) async {
      if (response.payload != null &&
          response.payload!.startsWith(Routes.chats) &&
          response.payload! != Routes.chats) {
        routerProvider.go(response.payload!);
      }
      streamHomeViewPageIndex.add(0);
    });

    _onMessageOpenedAppSub = FirebaseMessaging.onMessageOpenedApp.listen((
      message,
    ) {
      Log.info('Opened app from iOS/Remote push notification tap.');
      _openNotification(
        conversationId: _notificationDataValue(message, 'conversation_id'),
        kind: _notificationDataValue(message, 'notification_kind'),
      );
    });

    _nativeNotificationSub = NativeNotificationService.taps.listen(
      _openNativeNotification,
    );

    _widgetTapSub = HomeWidgetService.taps.listen((tap) {
      HomeWidgetService.consumeInitialTap();
      unawaited(_openWidgetTap(tap));
    });

    if (initialPage == 1) {
      Permission.camera.isGranted.then((hasPermission) {
        if (hasPermission && mounted) {
          unawaited(_mainCameraController.selectCamera(0, true));
        }
      });
    }

    unawaited(
      _initAsync().whenComplete(() {
        _startupChecksComplete = true;
        _scheduleReleaseNotesIfNeeded();
        _syncStoreReviewTimer();
      }),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_mainCameraController.sharedLinkForPreview == null &&
          ((widget.initialPage == 1 &&
                  !userService.currentUser.startWithCameraOpen) ||
              widget.initialPage == 0)) {
        streamHomeViewPageIndex.add(0);
      }
      Future.delayed(const Duration(seconds: 1), () {
        if (mounted) {
          setState(() {
            _startPreloading = true;
          });
        }
      });
    });

    // Registered after the callback above, so a shared link's switch to the
    // camera page follows its switch to the start page instead of being
    // undone by it.
    ShareIntentService.changes.addListener(_schedulePendingShare);
    _schedulePendingShare();
  }

  /// Takes the waiting share once this view is on screen. A frame later, so
  /// that routes the service closed or the router replaced are gone: a home
  /// view that is about to be disposed is then no longer on top and leaves
  /// the share to the one that replaces it.
  void _schedulePendingShare() {
    if (ShareIntentService.pending == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _openPendingShare())
      ..scheduleFrame();
  }

  void _openPendingShare() {
    if (!_isViewActive() || ShareIntentService.pending == null) return;
    final share = ShareIntentService.take();
    _openedShare = true;
    switch (share) {
      case IncomingLink(:final uri):
        unawaited(_openSharedLink(uri));
      case IncomingMedia(:final path, :final type):
        unawaited(_openSharedMedia(path, type));
      case null:
        break;
    }
  }

  Future<void> _openSharedLink(Uri uri) async {
    // A shared twonly profile or verification link opens its own flow.
    if (await handleIntentUrl(context, uri)) return;
    if (!mounted) return;
    _mainCameraController.setSharedLinkForPreview(uri);
    streamHomeViewPageIndex.add(1);
    if (await Permission.camera.isGranted && mounted) {
      await _mainCameraController.selectCamera(0, true);
    }
  }

  Future<void> _openSharedMedia(String path, MediaType type) async {
    try {
      final file = existingSharedFile(path);
      if (file == null) {
        Log.error('The shared file does not exist.');
        return;
      }
      final mediaId = await RustApi.initializeMediaUpload(
        mediaType: type.name,
        displayLimitInMilliseconds: userService.currentUser.defaultShowTime,
        isDraftMedia: false,
      );
      final mediaService = await MediaFileService.fromMediaId(mediaId);
      if (mediaService == null) {
        Log.error('Could not create a media file for the shared file');
        return;
      }
      await file.copy(mediaService.originalPath.path);
      if (!mounted) return;
      // The chat list waits behind the editor, as after sending from the
      // gallery.
      streamHomeViewPageIndex.add(0);
      await _openEditor(mediaService);
    } catch (error, stackTrace) {
      Log.error(
        'Could not open the shared file',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _openNativeNotification(NativeNotificationTap tap) {
    Log.info('Opened app from a native push notification tap.');
    _openNotification(conversationId: tap.conversationId, kind: tap.kind);
  }

  Future<void> _openWidgetTap(HomeWidgetTap tap) async {
    try {
      final group = tap.senderId == null
          ? null
          : await rust_groups
                .listGroups(
                  input: db_groups.GroupQuery(
                    filter: db_groups.GroupFilter.directContact,
                    contactId: tap.senderId,
                  ),
                  transaction: currentDatabaseSession(),
                )
                .then((rows) => rows.isEmpty ? null : rows.single);
      if (!mounted) return;
      routerProvider.go(
        group == null ? Routes.chats : Routes.chatsMessages(group.groupId),
      );
      streamHomeViewPageIndex.add(0);
    } catch (error) {
      Log.error('Could not open the widget sender chat: $error');
    }
  }

  void _openNotification({String? conversationId, String? kind}) {
    if (NativeNotificationService.opensOwnStory(kind)) {
      routerProvider.go(Routes.chatsOwnStory);
    } else if (conversationId != null &&
        NativeNotificationService.opensConversation(kind)) {
      routerProvider.go(Routes.chatsMessages(conversationId));
    }
    streamHomeViewPageIndex.add(0);
  }

  String? _notificationDataValue(RemoteMessage message, String key) {
    final value = message.data[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<void> _initAsync() async {
    final initialWidgetTap = HomeWidgetService.consumeInitialTap();
    if (initialWidgetTap != null) {
      await _openWidgetTap(initialWidgetTap);
      return;
    }
    final initialNativeTap =
        await NativeNotificationService.consumeInitialTap();
    if (initialNativeTap != null) {
      _openNativeNotification(initialNativeTap);
    }

    final notificationAppLaunchDetails = await flutterLocalNotificationsPlugin
        .getNotificationAppLaunchDetails();

    RemoteMessage? initialRemoteMessage;
    try {
      initialRemoteMessage = await FirebaseMessaging.instance
          .getInitialMessage();
    } catch (e) {
      Log.error('Could not get initial Firebase message: $e');
    }

    if (widget.initialPage == 0 ||
        initialRemoteMessage != null ||
        (notificationAppLaunchDetails != null &&
            notificationAppLaunchDetails.didNotificationLaunchApp)) {
      if (initialRemoteMessage != null) {
        Log.info('App launched from iOS/Remote push notification tap.');
        _openNotification(
          conversationId: _notificationDataValue(
            initialRemoteMessage,
            'conversation_id',
          ),
          kind: _notificationDataValue(
            initialRemoteMessage,
            'notification_kind',
          ),
        );
      } else if (notificationAppLaunchDetails?.didNotificationLaunchApp ??
          false) {
        final payload =
            notificationAppLaunchDetails?.notificationResponse?.payload;
        if (payload != null &&
            payload.startsWith(Routes.chats) &&
            payload != Routes.chats) {
          routerProvider.go(payload);
        }
        streamHomeViewPageIndex.add(0);
      }
    }

    final draftMedia = await (() async {
      final files = await rust_mediafiles.listMediaFiles(
        input: const db_mediafiles.MediaQuery(
          filter: db_mediafiles.MediaFilter.draft,
        ),
        transaction: currentDatabaseSession(),
      );
      return files.isEmpty ? null : files.single;
    })();
    // A share the user just sent to twonly wins over an old draft, which
    // stays saved for the next start.
    if (draftMedia != null &&
        !_openedShare &&
        ShareIntentService.pending == null) {
      await _openEditor(MediaFileService(draftMedia));
    }
  }

  /// Opens the editor on media that did not come from the camera, such as a
  /// restored draft. The camera may already be running, started with the
  /// app, and would keep running underneath the editor for as long as it is
  /// open. It is closed, and the camera page counts as hidden until the
  /// editor is left, so nothing starts it again in the meantime; the camera
  /// page starts it itself once it shows again.
  Future<void> _openEditor(MediaFileService mediaFileService) async {
    if (!mounted) return;
    _disableCameraTimer?.cancel();
    setState(() => _openEditors++);
    await _mainCameraController.suspendCamera();
    if (!mounted) return;
    try {
      await context.navPush(
        ShareImageEditorView(
          mediaFileService: mediaFileService,
          sharedFromGallery: true,
        ),
      );
    } finally {
      if (mounted) setState(() => _openEditors--);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    routerProvider.routerDelegate.removeListener(_onRouteChanged);
    ShareIntentService.changes.removeListener(_schedulePendingShare);
    _onMessageOpenedAppSub?.cancel();
    _homeViewPageIndexSub?.cancel();
    _selectNotificationSub?.cancel();
    _nativeNotificationSub?.cancel();
    _widgetTapSub?.cancel();
    _disableCameraTimer?.cancel();
    _storeReviewTimer?.cancel();
    _offsetRatioNotifier.dispose();
    _contactsCountSub?.cancel();
    _chatsShownNotifier.dispose();
    _chatListPresence.dispose();
    _hasContacts.dispose();
    _memoriesSelection
      ..removeListener(_onMemoriesSelectionChanged)
      ..dispose();
    _mainCameraController.pinchZoomActive.removeListener(
      _onCameraPinchChanged,
    );
    _mainCameraController.setState = null;
    _mainCameraController.closeCamera();
    super.dispose();
  }

  void _onMemoriesSelectionChanged() {
    final selection = _memoriesSelection.value;
    if (selection != null) _lastMemoriesSelection = selection;
    final selecting = selection != null;
    if (selecting == _memoriesSelecting || !mounted) return;
    setState(() {
      _memoriesSelecting = selecting;
      // The navigation bar comes back with the selection's end, even if the
      // memories were scrolled down when it began.
      if (!selecting) _isBottomNavVisible = true;
    });
  }

  /// Locks the page swipe while two fingers pinch the camera, see the
  /// physics in [build].
  void _onCameraPinchChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_mainCameraController.pinchZoomActive.value) return;
    // The first finger may have slid the pages a little before the second
    // one landed. The lock stops that drag where it is, without snapping, so
    // the camera page is brought back in full once the lock applies.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_mainCameraController.pinchZoomActive.value ||
          !_homeViewPageController.hasClients) {
        return;
      }
      if (_homeViewPageController.page != 1) {
        _homeViewPageController.animateToPage(
          1,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _isViewActive() {
    if (!mounted) return false;
    return ModalRoute.of(context)?.isCurrent ?? false;
  }

  void _onRouteChanged() {
    _schedulePendingShare();
    _scheduleReleaseNotesIfNeeded();
    _syncStoreReviewTimer();
  }

  void _scheduleReleaseNotesIfNeeded() {
    if (!_startupChecksComplete ||
        _releaseNotesCheckScheduled ||
        _activePageIdx != 0) {
      return;
    }
    _releaseNotesCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _releaseNotesCheckScheduled = false;
      if (!mounted || _activePageIdx != 0 || !_isViewActive()) return;
      unawaited(_showStartupSheets());
    });
  }

  Future<void> _showStartupSheets() async {
    final releaseNotesShown = await ReleaseNotesPresenter.showIfNeeded(
      context,
      releaseNotices,
    );
    // One sheet per app start is enough.
    if (releaseNotesShown) {
      BackupReminderPresenter.skipThisSession();
      MemoriesBackupReminderPresenter.skipThisSession();
      StoreReviewPromptPresenter.skipThisSession();
      return;
    }
    if (!mounted) return;
    if (await BackupReminderPresenter.showIfNeeded(context)) {
      MemoriesBackupReminderPresenter.skipThisSession();
      StoreReviewPromptPresenter.skipThisSession();
      return;
    }
    if (!mounted) return;
    if (await MemoriesBackupReminderPresenter.showIfNeeded(context)) {
      StoreReviewPromptPresenter.skipThisSession();
    }
  }

  bool get _isChatListShown =>
      _startupChecksComplete &&
      _activePageIdx == 0 &&
      _offsetFromOne == 1 &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      _isViewActive();

  /// Runs the store review countdown only while the chat list is shown, so
  /// it restarts whenever the user swipes away, opens a chat or leaves the
  /// app.
  void _syncStoreReviewTimer() {
    if (!_isChatListShown || !StoreReviewPromptPresenter.isDue) {
      _storeReviewTimer?.cancel();
      _storeReviewTimer = null;
      return;
    }
    _storeReviewTimer ??= Timer(StoreReviewPromptPresenter.delay, () {
      _storeReviewTimer = null;
      if (!_isChatListShown) return;
      unawaited(StoreReviewPromptPresenter.showIfDue(context));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _schedulePendingShare();
      _scheduleReleaseNotesIfNeeded();
      _syncStoreReviewTimer();
      if (AppState.hasCameraPermissions &&
          _offsetRatio < 1 &&
          !_mainCameraController.isSharePreviewIsShown &&
          _isViewActive() &&
          !_mainCameraController.cameraRunning &&
          !_mainCameraController.initCameraStarted) {
        unawaited(
          _mainCameraController.selectCamera(
            _mainCameraController.selectedCameraDetails.cameraId,
            false,
          ),
        );
      }
    } else if (state == AppLifecycleState.inactive) {
      // Still on screen: the next start of the camera begins with this.
      if (_offsetRatio == 0) _mainCameraController.rememberLastFrame();
    } else if (state == AppLifecycleState.paused) {
      _syncStoreReviewTimer();
      unawaited(_mainCameraController.suspendCamera());
    }
  }

  bool _onPageView(ScrollNotification notification) {
    _disableCameraTimer?.cancel();

    // Only the memories hide the bar: scrolling the chat list must not leave
    // it hidden for when the memories open.
    if (notification.depth > 0 &&
        notification.metrics.axis == Axis.vertical &&
        _activePageIdx == 2) {
      final canScroll =
          notification.metrics.maxScrollExtent >
          notification.metrics.minScrollExtent;
      if (!canScroll || notification.metrics.pixels < 100) {
        _showBottomNav();
      } else if (notification is ScrollUpdateNotification) {
        final delta = notification.scrollDelta ?? 0;
        if (delta > 0) {
          _bottomNavScrolledDown += delta;
          if (_bottomNavScrolledDown >= _bottomNavHideScrollDistance &&
              _isBottomNavVisible) {
            setState(() {
              _isBottomNavVisible = false;
            });
          }
        } else if (delta < 0) {
          _bottomNavScrolledDown = 0;
          if (delta < -5) _showBottomNav();
        }
      }
    }

    // The camera page is still fully shown when a swipe away starts.
    if (notification.depth == 0 &&
        notification is ScrollStartNotification &&
        _offsetRatio == 0) {
      _mainCameraController.rememberLastFrame();
    }

    if (notification.depth == 0) {
      _applyPageOffset(_homeViewPageController.page ?? 0);
      if (notification is ScrollEndNotification) {
        _scheduleReleaseNotesIfNeeded();
      }
      _syncStoreReviewTimer();
    }

    if (AppState.hasCameraPermissions &&
        !_mainCameraController.cameraRunning &&
        !_mainCameraController.initCameraStarted &&
        _offsetRatio < 1 &&
        _isViewActive()) {
      unawaited(
        _mainCameraController.selectCamera(
          _mainCameraController.selectedCameraDetails.cameraId,
          false,
        ),
      );
    }

    if (_offsetRatio == 1) {
      _disableCameraTimer = Timer(const Duration(milliseconds: 500), () async {
        await _mainCameraController.suspendCamera();
        _mainCameraController.sharedLinkForPreview = null;
        _disableCameraTimer = null;
      });
    }
    return false;
  }

  /// Brings the navigation bar back and starts the distance it takes to
  /// hide it again over.
  void _showBottomNav() {
    _bottomNavScrolledDown = 0;
    if (_isBottomNavVisible) return;
    setState(() {
      _isBottomNavVisible = true;
    });
  }

  /// What the pages show apart from the fades. Only a change here rebuilds
  /// this view during a swipe.
  Object get _layoutState => (
    _activePageIdx,
    _offsetFromOne == 1,
    _offsetRatio == 0,
    _offsetRatio > 0.25,
    (_offsetRatio * 4) % 1 == 0,
  );

  void _applyPageOffset(double page) {
    final before = _layoutState;
    _offsetFromOne = 1.0 - page;
    _offsetRatio = _offsetFromOne.abs();
    _chatsShownNotifier.value = _offsetFromOne.clamp(0.0, 1.0);
    _offsetRatioNotifier.value = _offsetRatio;
    _chatListPresence.value = _presenceFor(_offsetFromOne);
    _mainCameraController.qrScanningPaused = _offsetRatio != 0;
    final pageIdx = page.round();
    // The memories always open with the bar shown, however they were left.
    if (pageIdx != _activePageIdx) {
      _isBottomNavVisible = true;
      _bottomNavScrolledDown = 0;
    }
    _activePageIdx = pageIdx;
    if (_layoutState != before) setState(() {});
  }

  static ChatListPresence _presenceFor(double offsetFromOne) =>
      offsetFromOne == 1
      ? ChatListPresence.settled
      : offsetFromOne > 0
      ? ChatListPresence.sliding
      : ChatListPresence.hidden;

  /// The camera keeps out of the space of the bottom bar, as it did before
  /// the bar floated over the pages: its preview, its tap area and its
  /// controls end where the bar starts. [context] is the scaffold body's,
  /// whose bottom padding is the height of the bar.
  Widget _cameraLayer(BuildContext context, Widget child, {double? bottom}) {
    // The bar's height, less its empty top margin: the camera ends at the
    // pill. See HomeNavigationBar.occupiedHeight, which the editor keeps
    // free below the picture to match.
    final inset = MediaQuery.paddingOf(context).bottom;
    final barTop = inset > HomeNavigationBar.topPadding
        ? inset - HomeNavigationBar.topPadding
        : inset;
    return Positioned(
      left: 0,
      top: 0,
      right: 0,
      bottom: bottom ?? barTop,
      child: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: child,
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return Stack(
      children: <Widget>[
        _cameraLayer(
          context,
          Stack(
            children: [
              MainCameraPreview(mainCameraController: _mainCameraController),
            ],
          ),
        ),
        // Opacity only updates its layer while the swipe moves; a changing
        // color would repaint this whole stack on every frame instead.
        Positioned.fill(
          child: ValueListenableBuilder<double>(
            valueListenable: _offsetRatioNotifier,
            builder: (context, ratio, surface) => Opacity(
              opacity: ratio.clamp(0.0, 1.0),
              child: surface,
            ),
            child: ColoredBox(color: context.color.surface),
          ),
        ),
        NotificationListener<ScrollNotification>(
          onNotification: _onPageView,
          child: Positioned.fill(
            child: CustomScrollView(
              scrollDirection: Axis.horizontal,
              // Dropping the drag ability also ends a swipe already under
              // way, so the pinch's fingers no longer move the pages.
              physics:
                  _mainCameraController.pinchZoomActive.value ||
                      _memoriesSelecting
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              controller: _homeViewPageController,
              scrollCacheExtent: _startPreloading
                  ? const ScrollCacheExtent.viewport(1)
                  : null,
              slivers: [
                SliverFillViewport(
                  delegate: SliverChildListDelegate([
                    // The emoji animations pause while the list slides.
                    TickerMode(
                      enabled: _offsetFromOne == 1,
                      child: _chatListView,
                    ),
                    Container(),
                    _memoriesView,
                  ]),
                ),
              ],
            ),
          ),
        ),
        _cameraLayer(
          context,
          _offsetRatio == 0
              ? GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onDoubleTap: _mainCameraController.onDoubleTap,
                  onTapDown: _mainCameraController.onTapDown,
                )
              : const SizedBox.shrink(),
        ),
        _cameraLayer(
          context,
          ValueListenableBuilder<double>(
            valueListenable: _offsetRatioNotifier,
            builder: (context, ratio, controls) =>
                Opacity(opacity: 1 - (ratio * 4) % 1, child: controls),
            child: CameraPreviewControllerView(
              key: const ValueKey('camera_controls'),
              mainController: _mainCameraController,
              // The camera preview ends at the navigation bar's pill.
              editorBottomBarHeight: HomeNavigationBar.occupiedHeight,
              isVisible:
                  ((1 - (_offsetRatio * 4) % 1) == 1) &&
                  _activePageIdx == 1 &&
                  !_editorOpen,
            ),
          ),
          bottom: (_offsetRatio > 0.25)
              ? MediaQuery.sizeOf(context).height * 2
              : null,
        ),
        _qrCodeButton(),
      ],
    );
  }

  /// The QR code button floats centered above the new chat button at the
  /// end of the bottom bar, and comes and goes with it.
  Widget _qrCodeButton() {
    const size = 44.0;
    final screen = MediaQuery.of(context);
    return PositionedDirectional(
      end:
          HomeNavigationBar.trailingCenterFromEnd(
            screen.size.width,
            screen.padding,
          ) -
          size / 2,
      bottom: HomeNavigationBar.topFromBottom(screen.padding) + 12,
      child: ValueListenableBuilder<bool>(
        valueListenable: _hasContacts,
        builder: (context, hasContacts, button) => hasContacts
            ? ValueListenableBuilder<double>(
                valueListenable: _chatsShownNotifier,
                builder: (context, shown, button) {
                  final t = Curves.easeOut.transform(shown);
                  return IgnorePointer(
                    ignoring: t < 0.5,
                    child: Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scale: 0.6 + 0.4 * t,
                        child: button,
                      ),
                    ),
                  );
                },
                child: button,
              )
            : const SizedBox.shrink(),
        child: HomeBarButton(
          icon: FontAwesomeIcons.qrcode,
          label: context.lang.profileYourQrCode,
          size: size,
          onPressed: () => context.push(Routes.settingsPublicProfile),
        ),
      ),
    );
  }

  Future<void> _selectPage(int index) async {
    _activePageIdx = index;
    await _homeViewPageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    if (mounted) {
      setState(() {});
      _scheduleReleaseNotesIfNeeded();
      _syncStoreReviewTimer();
    }
  }

  /// Cross-fades from the [navigationBar] to the memories' selection bar
  /// while [selecting], the one sinking and shrinking a little as the other
  /// rises into its place. The navigation bar stays built underneath, so its
  /// indicator is where it was when the selection ends.
  Widget _withSelectionBar({
    required bool selecting,
    required Widget navigationBar,
  }) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selecting ? 1 : 0),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      child: navigationBar,
      builder: (context, t, navigationBar) {
        final lastSelection = _lastMemoriesSelection;
        final navShown = (1 - t * 1.4).clamp(0.0, 1.0);
        final selectionShown = ((t - 0.15) / 0.85).clamp(0.0, 1.0);
        return Stack(
          children: [
            IgnorePointer(
              ignoring: t > 0.5,
              child: Opacity(
                opacity: navShown,
                child: Transform.translate(
                  offset: Offset(0, 12 * t),
                  child: Transform.scale(
                    scale: 1 - 0.06 * t,
                    child: navigationBar,
                  ),
                ),
              ),
            ),
            if (lastSelection != null && t > 0)
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: t < 0.5,
                  child: Opacity(
                    opacity: selectionShown,
                    child: Transform.translate(
                      offset: Offset(0, 12 * (1 - t)),
                      child: Transform.scale(
                        scale: 0.94 + 0.06 * t,
                        // Rebuilt as the selection changes, which does not
                        // rebuild this view.
                        child: ValueListenableBuilder<MemoriesSelection?>(
                          valueListenable: _memoriesSelection,
                          builder: (context, selection, _) =>
                              MemoriesSelectionBar(
                                selection: selection ?? lastSelection,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selecting = _memoriesSelecting && _activePageIdx == 2;
    final barShown = _activePageIdx != 2 || _isBottomNavVisible || selecting;
    // The frosted navigation bar and QR code button blur the same backdrop:
    // grouped, the GPU reads it once a frame instead of once per filter.
    return BackdropGroup(
      child: Scaffold(
        // The pages run on under the floating bar, so the chats and memories
        // show through around it. Their scroll views keep their last rows
        // clear of it through the bottom padding the scaffold adds.
        extendBody: true,
        body: Builder(
          builder: _buildBody,
        ),
        // While the memories scroll down, the bar slides off the bottom
        // and comes back up when they scroll up. It keeps its place in the
        // layout, so the pages under it do not jump as it goes.
        bottomNavigationBar: HomeBarSwipeGuard(
          barShown: barShown,
          child: IgnorePointer(
            ignoring: !barShown,
            child: AnimatedSlide(
              offset: barShown ? Offset.zero : const Offset(0, 1.1),
              duration: const Duration(milliseconds: 280),
              curve: barShown ? Curves.easeOutCubic : Curves.easeInCubic,
              child: ValueListenableBuilder<bool>(
                valueListenable: _hasContacts,
                // The editor opens over the camera as a see-through route,
                // so the bar's shadow would show below its buttons. It is
                // not painted while the editor is shown, but keeps its
                // place so the camera underneath does not move.
                builder: (context, hasContacts, _) => Visibility(
                  visible: !_mainCameraController.isSharePreviewIsShown,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: _withSelectionBar(
                    selecting: selecting,
                    navigationBar: HomeNavigationBar(
                      pageController: _homeViewPageController,
                      currentIndex: _activePageIdx,
                      onSelect: _selectPage,
                      dragEnabled: !_mainCameraController.pinchZoomActive.value,
                      trailing: hasContacts
                          ? HomeBarButton(
                              icon: FontAwesomeIcons.penToSquare,
                              label: context.lang.homeNewChat,
                              primary: true,
                              onPressed: () =>
                                  context.push(Routes.chatsStartNewChat),
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

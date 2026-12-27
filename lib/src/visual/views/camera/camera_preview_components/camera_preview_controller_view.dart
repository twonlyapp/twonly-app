import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:clock/clock.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/services/location_metadata.service.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/permission_requests.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/hq_image.helper.dart';
import 'package:twonly/src/visual/helpers/media_view_sizing.helper.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/camera_bottom_controls.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/camera_scanned_overlay.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/camera_selfie_flash.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/camera_top_actions.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/face_filter_carousel.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_volume_control.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/permissions_view.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/send_to.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/video_recording_budget.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/video_recording_time.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor.view.dart';
import 'package:twonly/src/visual/views/home.view.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';

class SelectedCameraDetails {
  double maxAvailableZoom = 1;
  double minAvailableZoom = 1;
  int cameraId = 0;
  bool isZoomAble = false;
  bool isFlashOn = false;
  double scaleFactor = 1;
  bool cameraLoaded = false;
}

class CameraPreviewControllerView extends StatefulWidget {
  const CameraPreviewControllerView({
    required this.mainController,
    required this.isVisible,
    this.hideControllers = false,
    super.key,
    this.sendToGroup,
    this.editorBottomBarHeight,
  });

  final MainCameraController mainController;
  final Group? sendToGroup;
  final bool isVisible;
  final bool hideControllers;

  /// Passed on as [ShareImageEditorView.bottomBarHeight]: what lies below the
  /// camera preview, such as the home navigation bar.
  final double? editorBottomBarHeight;

  @override
  State<CameraPreviewControllerView> createState() =>
      _CameraPreviewControllerViewState();
}

class _CameraPreviewControllerViewState
    extends State<CameraPreviewControllerView> {
  Future<bool>? _permissionsFuture;

  @override
  void initState() {
    super.initState();
    _permissionsFuture = checkPermissions().then((hasPermission) {
      if (hasPermission && mounted) {
        setState(() {
          AppState.hasCameraPermissions = true;
        });
      }
      return hasPermission;
    });
  }

  @override
  Widget build(BuildContext context) {
    widget.mainController.scanHighlightColor = context.appColor(
      AppColor.scanHighlight,
    );
    if (AppState.hasCameraPermissions) {
      return CameraPreviewView(
        sendToGroup: widget.sendToGroup,
        mainCameraController: widget.mainController,
        isVisible: widget.isVisible,
        hideControllers: widget.hideControllers,
        editorBottomBarHeight: widget.editorBottomBarHeight,
      );
    }

    return FutureBuilder<bool>(
      future: _permissionsFuture,
      builder: (context, snap) {
        if (snap.hasData) {
          if (snap.data!) {
            return CameraPreviewView(
              sendToGroup: widget.sendToGroup,
              mainCameraController: widget.mainController,
              isVisible: widget.isVisible,
              hideControllers: widget.hideControllers,
              editorBottomBarHeight: widget.editorBottomBarHeight,
            );
          } else {
            return PermissionHandlerView(
              triggerPermissionRequest: widget.isVisible,
              onSuccess: () {
                setState(() {
                  AppState.hasCameraPermissions = true;
                  _permissionsFuture = Future.value(true);
                });
                widget.mainController.selectCamera(0, true);
              },
            );
          }
        } else {
          return Container();
        }
      },
    );
  }
}

class CameraPreviewView extends StatefulWidget {
  const CameraPreviewView({
    required this.mainCameraController,
    required this.isVisible,
    required this.hideControllers,
    super.key,
    this.sendToGroup,
    this.editorBottomBarHeight,
  });

  final MainCameraController mainCameraController;
  final Group? sendToGroup;
  final bool isVisible;
  final bool hideControllers;

  /// See [CameraPreviewControllerView.editorBottomBarHeight].
  final double? editorBottomBarHeight;

  @override
  State<CameraPreviewView> createState() => _CameraPreviewViewState();
}

class _CameraPreviewViewState extends State<CameraPreviewView>
    with WidgetsBindingObserver {
  bool _galleryLoadedImageIsShown = false;
  bool _showSelfieFlash = false;
  double _basePanY = 0;
  double _baseScaleFactor = 0;
  bool _hasAudioPermission = true;
  DateTime? _videoRecordingStarted;
  Timer? _videoRecordingTimer;
  bool _videoRecordingLocked = false;
  Duration _currentMaxRecordingTime = Duration.zero;

  /// Where each finger on the camera is, for the two-finger pinch zoom.
  final Map<int, Offset> _pinchPointers = {};

  /// Distance between the two pinching fingers when the pinch was last
  /// measured from, or null while no pinch zooms.
  double? _pinchStartSpan;
  double _pinchStartScale = 1;

  DateTime _currentTime = clock.now();
  final GlobalKey keyTriggerButton = GlobalKey();
  final GlobalKey keyLockButton = GlobalKey();
  final _faceFilterController = FaceFilterCarouselController();
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  MainCameraController get mc => widget.mainCameraController;

  late final _volumeControl = CameraVolumeControl(
    onPressed: () async {
      if (mounted && widget.isVisible) await takePicture();
    },
  );
  StreamSubscription<void>? _userUpdates;
  late bool _usesLocation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _usesLocation = LocationMetadataService.usesLocation(
      userService.currentUser,
    );
    _userUpdates = userService.onUserUpdated.listen((_) {
      final enabled = LocationMetadataService.usesLocation(
        userService.currentUser,
      );
      final wasEnabled = _usesLocation;
      _usesLocation = enabled;
      // The camera can remain mounted while settings are open, so enabling
      // location does not necessarily cause a visibility change.
      if (enabled && !wasEnabled) _prewarmMemoryLocation();
    });
    unawaited(VideoRecordingBudget.ensureLoaded());
    initVolumeControl();
    initAsync();
    mc.onDualCameraFailed = () {
      if (mounted) showSnackbar(context, context.lang.dualCameraFailed);
    };
    unawaited(mc.loadDualCameraSupport());
    _checkAndInitCamera();
    _prewarmMemoryLocation();
  }

  @override
  void didUpdateWidget(covariant CameraPreviewView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isVisible != widget.isVisible) {
      if (widget.isVisible) {
        initVolumeControl();
        _checkAndInitCamera();
        _prewarmMemoryLocation();
      } else {
        _deInitVolumeControl();
      }
    }
  }

  void _prewarmMemoryLocation() {
    // QR scanning deliberately does not touch location. A normal camera view
    // has controllers and can create a Memory, so start looking as soon as it
    // becomes visible instead of waiting for the shutter.
    if (!widget.isVisible || widget.hideControllers) return;
    unawaitedRustCall(
      RustApi.prewarmMemoryLocation(),
      'prewarmMemoryLocation',
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _prewarmMemoryLocation();
      if (Platform.isIOS || Platform.isAndroid) unawaited(initVolumeControl());
    } else if (Platform.isIOS || Platform.isAndroid) {
      unawaited(_deInitVolumeControl());
    }
  }

  void _checkAndInitCamera() {
    if (widget.isVisible && !mc.cameraRunning && !mc.initCameraStarted) {
      unawaited(
        mc.selectCamera(
          mc.selectedCameraDetails.cameraId,
          false,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_userUpdates?.cancel());
    _videoRecordingTimer?.cancel();
    _deInitVolumeControl();
    _pinchPointers.clear();
    mc.onDualCameraFailed = null;
    if (mc.pinchZoomActive.value) {
      // Not right away: the tree is locked while widgets are disposed, and
      // the home view rebuilds on this change.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        mc.pinchZoomActive.value = false;
      });
    }
    super.dispose();
  }

  Future<void> initVolumeControl() async {
    if (!mounted || !widget.isVisible || mc.isSharePreviewIsShown) return;
    if (Platform.isIOS || Platform.isAndroid) await _volumeControl.start();
  }

  Future<void> _deInitVolumeControl() async {
    if (Platform.isIOS || Platform.isAndroid) await _volumeControl.stop();
  }

  Future<void> initAsync() async {
    _hasAudioPermission = await Permission.microphone.isGranted;
    if (!mounted) return;

    if (!_hasAudioPermission &&
        !userService.currentUser.requestedAudioPermission) {
      await UserService.update((u) => u.requestedAudioPermission = true);
      await requestMicrophonePermission();
    }
  }

  Future<void> requestMicrophonePermission() async {
    if (!mounted) return;
    try {
      final statuses = await requestPermissions([
        Permission.microphone,
      ]);
      if (!mounted) return;
      if (statuses[Permission.microphone]?.isPermanentlyDenied == true) {
        await openAppSettings();
      } else {
        _hasAudioPermission = await Permission.microphone.isGranted;
        if (!mounted) return;
        setState(() {
          // _hasAudioPermission
        });
      }
    } catch (error, stackTrace) {
      Log.warn('Microphone permission request failed', error, stackTrace);
    }
  }

  Future<void> updateScaleFactor(double newScale) async {
    if (mc.selectedCameraDetails.scaleFactor == newScale ||
        mc.cameraController == null) {
      return;
    }
    try {
      if (mc.cameraController!.value.isInitialized) {
        await mc.cameraController!.setZoomLevel(
          newScale.clamp(
            mc.selectedCameraDetails.minAvailableZoom,
            mc.selectedCameraDetails.maxAvailableZoom,
          ),
        );
      }
    } on CameraException catch (e) {
      Log.warn('Failed to set zoom level: $e');
    }
    setState(() {
      mc.selectedCameraDetails.scaleFactor = newScale;
    });
  }

  bool get _canPinchZoom {
    final controller = mc.cameraController;
    return widget.isVisible &&
        controller != null &&
        controller.value.isInitialized &&
        mc.selectedCameraDetails.isZoomAble &&
        !mc.isSharePreviewIsShown &&
        // While the shutter is held for a recording, that finger zooms.
        !(mc.isVideoRecording && !_videoRecordingLocked);
  }

  void _onPinchPointerDown(PointerDownEvent event) {
    _pinchPointers[event.pointer] = event.position;
    _restartPinch();
  }

  void _onPinchPointerMove(PointerMoveEvent event) {
    if (!_pinchPointers.containsKey(event.pointer)) return;
    _pinchPointers[event.pointer] = event.position;
    final startSpan = _pinchStartSpan;
    if (startSpan == null || !_canPinchZoom) return;
    final details = mc.selectedCameraDetails;
    final scale = (_pinchStartScale * _pinchSpan() / startSpan).clamp(
      details.minAvailableZoom,
      details.maxAvailableZoom,
    );
    if (scale == details.scaleFactor) return;
    setState(() => details.scaleFactor = scale);
    unawaited(_applyZoom(scale));
  }

  void _onPinchPointerGone(PointerEvent event) {
    if (_pinchPointers.remove(event.pointer) == null) return;
    _restartPinch();
  }

  /// Measures the pinch again from the fingers now down, so a finger joining
  /// or leaving continues the zoom from where it is instead of jumping.
  void _restartPinch() {
    if (!mounted) return;
    final pinching = _pinchPointers.length >= 2;
    mc.pinchZoomActive.value = pinching;
    if (pinching && _canPinchZoom) {
      _pinchStartSpan = max(_pinchSpan(), 1);
      _pinchStartScale = mc.selectedCameraDetails.scaleFactor;
    } else {
      _pinchStartSpan = null;
    }
  }

  /// Distance between the first two fingers on the camera.
  double _pinchSpan() {
    final points = _pinchPointers.values.take(2).toList();
    return (points[0] - points[1]).distance;
  }

  /// Hands each zoom level to the camera straight away. Not one call after
  /// the other: on Android a call only completes once the zoom has reached a
  /// frame, several frames later, so waiting for it made the zoom trail the
  /// fingers. CameraX keeps only the newest request and cancels older ones.
  Future<void> _applyZoom(double level) async {
    final controller = mc.cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      await controller.setZoomLevel(level);
    } on CameraException catch (e) {
      Log.warn('Failed to set zoom level: $e');
    }
  }

  Future<Uint8List?> loadAndDeletePictureFromFile(XFile picture) async {
    try {
      // Load the image into bytes
      final imageBytes = await picture.readAsBytes();
      // Remove the image file
      await File(picture.path).delete();
      return imageBytes;
    } catch (e) {
      if (mounted) {
        showSnackbar(
          context,
          'Error loading picture: $e',
        );
        Log.error(e);
      }
      return null;
    }
  }

  Future<void> takePicture() async {
    if (!mounted) return;
    if (mc.isSharePreviewIsShown || mc.isVideoRecording) return;
    // A press while the camera starts takes the photo once it shows the
    // scene; before, the preview holds an old frame or none.
    if (!await mc.waitForLivePreview() || !mounted) return;
    if (mc.isSharePreviewIsShown || mc.isVideoRecording) return;
    if (mc.dualCameraEnabled) return _takeDualPicture();

    setState(() {
      mc.isSharePreviewIsShown = true;
    });
    if (mc.selectedCameraDetails.isFlashOn) {
      if (isFront) {
        setState(() {
          _showSelfieFlash = true;
        });
      } else {
        await mc.setFlashMode(FlashMode.torch);
      }
      await Future.delayed(const Duration(milliseconds: 1000));
    }

    if (!mounted) return;

    // HQ images: the camera also takes its own photo, which replaces the
    // screenshot in the editor once it is ready. Started first, so it shows
    // the moment of the tap.
    // The camera's own photo has no face filter on it.
    final still =
        hqImagesEnabled(userService.currentUser) &&
            mc.faceFilter == FaceFilterType.none
        ? mc.takeStill()
        : null;

    if (still == null) {
      await mc.cameraController?.pausePreview();
      if (!mounted) {
        return;
      }
      await _turnOffFlash();
    } else {
      // Pausing unbinds the preview on Android, which can abort the photo.
      // The editor covers the preview and closes the camera once the photo
      // is in. The torch lights the photo, so it stays on until then.
      unawaited(still.whenComplete(_turnOffFlash));
    }

    if (!mounted) {
      return;
    }

    final image = await _captureCameraPicture(
      mc.screenshotController,
      MediaQuery.devicePixelRatioOf(context),
    );
    if (image == null || !mounted) {
      // Nothing to compare the photo with, so it is not used.
      unawaited(
        still
            ?.then((file) async {
              if (file != null) await File(file.path).delete();
            })
            .catchError((Object _) {}),
      );
    }
    if (!mounted) return;
    if (image == null) {
      // Opening the editor would show and send an empty picture. Give the
      // shutter back instead so the user can simply take it again.
      await _resumePreviewAfterFailedHandoff();
      if (mounted) setState(() => mc.isSharePreviewIsShown = false);
      return;
    }

    // A light tap the moment the picture is in, like a shutter.
    unawaited(HapticFeedback.lightImpact());

    final shouldReturn = await pushMediaEditor(
      image,
      null,
      hqImage: still == null ? null : prepareHqImage(still, image.image!),
    );
    if (!mounted || shouldReturn) {
      return;
    }
    setState(() {
      mc.isSharePreviewIsShown = false;
    });
  }

  /// The dual camera's photos, one per press of the shutter. The first press
  /// takes the shown camera's photo and brings the other camera onto the
  /// screen, with the first photo small in the corner. The second press takes
  /// the other camera's photo when the user is ready. The editor gets the
  /// first photo as the picture and the second as a movable inset.
  Future<void> _takeDualPicture() async {
    final first = mc.dualFirstShot;
    if (first == null) return _takeFirstDualPhoto();
    return _takeSecondDualPhoto(first);
  }

  Future<void> _takeFirstDualPhoto() async {
    final firstCameraId = mc.selectedCameraDetails.cameraId;
    final otherCameraId = mc.isDualCamera ? null : mc.otherLensCameraId;
    setState(() => mc.isSharePreviewIsShown = true);
    final image = await _captureCameraPicture(
      mc.screenshotController,
      MediaQuery.devicePixelRatioOf(context),
    );
    if (!mounted) return;
    if (image == null || !mc.dualCameraEnabled) {
      setState(() => mc.isSharePreviewIsShown = false);
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    mc
      ..dualFirstShot = image
      ..dualFirstCameraId = firstCameraId;
    if (mc.isDualCamera) {
      // Both cameras run: the other one only has to become the large one.
      mc.swapDualCameras();
    } else if (otherCameraId != null) {
      await mc.selectCamera(otherCameraId, false);
    }
    if (mounted) setState(() => mc.isSharePreviewIsShown = false);
  }

  Future<void> _takeSecondDualPhoto(ScreenshotImageHelper first) async {
    setState(() => mc.isSharePreviewIsShown = true);
    final second = await _captureCameraPicture(
      mc.screenshotController,
      MediaQuery.devicePixelRatioOf(context),
    );
    if (!mounted) return;
    // The camera may have closed meanwhile, which drops the first photo.
    if (second == null || !identical(mc.dualFirstShot, first)) {
      setState(() => mc.isSharePreviewIsShown = false);
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    final returnToCameraId = mc.dualFirstCameraId;
    mc
      ..dualFirstShot = null
      ..dualFirstCameraId = null;
    if (!mc.isDualCamera) {
      try {
        await mc.cameraController?.pausePreview();
      } on CameraException catch (e) {
        Log.info('Could not pause the preview after the dual photo: $e');
      }
      if (!mounted) return;
    }
    final shouldReturn = await pushMediaEditor(
      first,
      null,
      dualCameraInset: second,
      returnToCameraId: returnToCameraId,
    );
    if (!mounted || shouldReturn) return;
    setState(() => mc.isSharePreviewIsShown = false);
  }

  /// Drops the dual camera's first photo and shows its camera again, to take
  /// the first photo anew.
  Future<void> _discardDualFirstShot() async {
    final firstCameraId = mc.dualFirstCameraId;
    if (mc.dualFirstShot == null || mc.isSharePreviewIsShown) return;
    mc
      ..dualFirstShot = null
      ..dualFirstCameraId = null;
    setState(() {});
    if (mc.isDualCamera) {
      mc.swapDualCameras();
    } else if (firstCameraId != null) {
      await mc.selectCamera(firstCameraId, false);
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleDualCamera() async {
    if (mc.dualFirstShot != null) await _discardDualFirstShot();
    if (!mounted) return;
    await mc.setDualCameraEnabled(!mc.dualCameraEnabled);
    if (mounted) setState(() {});
  }

  /// Switches HQ photos on or off. Without a plan that includes them, the
  /// tap opens the plans; a plan bought there switches them on.
  Future<void> _toggleHqImages() async {
    final wasOn = hqImagesEnabled(userService.currentUser);
    if (!hqImagesAllowed(userService.currentUser.subscriptionPlan)) {
      await context.push(Routes.settingsSubscription);
      if (!mounted ||
          !hqImagesAllowed(userService.currentUser.subscriptionPlan)) {
        return;
      }
    }
    await UserService.update((user) => user.hqImages = !wasOn);
    if (!mounted) return;
    setState(() {});
    // CameraX sets the photo size when the camera is created.
    if (Platform.isAndroid && !mc.isVideoRecording) {
      await mc.selectCamera(mc.selectedCameraDetails.cameraId, false);
    }
  }

  Future<void> _turnOffFlash() async {
    if (mc.cameraController?.value.flashMode == FlashMode.off) return;
    try {
      await mc.setFlashMode(FlashMode.off);
    } on CameraException catch (error) {
      // The camera may already be closed, which turns the torch off as well.
      Log.info('Could not turn off the flash: $error');
    }
  }

  /// The camera picture is a screenshot of the preview. A preview that has
  /// not reached the layer tree yet captures as transparent pixels, which the
  /// editor (laid over the paused preview) would not even reveal. Such a
  /// capture is taken again on a later frame and never handed on.
  Future<ScreenshotImageHelper?> _captureCameraPicture(
    ScreenshotController controller,
    double pixelRatio,
  ) async {
    const attempts = 5;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      final image = await controller.capture(pixelRatio: pixelRatio);
      if (!mounted) return null;
      if (image != null && await image.showsOpaquePicture()) return image;
      image?.image?.dispose();
      Log.warn('Camera capture $attempt of $attempts was transparent');
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) return null;
    }
    Log.error('Camera capture stayed transparent, picture not taken');
    return null;
  }

  Future<bool> pushMediaEditor(
    ScreenshotImageHelper? screenshotImage,
    File? videoFilePath, {
    bool sharedFromGallery = false,
    MediaType? mediaType,
    Future<ScreenshotImageHelper?>? hqImage,
    ScreenshotImageHelper? dualCameraInset,
    int? returnToCameraId,
  }) async {
    final type =
        mediaType ??
        ((videoFilePath != null) ? MediaType.video : MediaType.image);
    final mediaId = await RustApi.initializeMediaUpload(
      mediaType: type.name,
      displayLimitInMilliseconds: userService.currentUser.defaultShowTime,
      isDraftMedia: true,
    );
    final mediaFileService = await MediaFileService.fromMediaId(mediaId);
    if (!mounted) return true;

    if (mediaFileService == null) {
      Log.error('Could not generate media file service');
      return false;
    }

    if (videoFilePath != null) {
      videoFilePath.copySync(mediaFileService.originalPath.path);
      // Imported paths can point to saved Memories that must be kept.
      if (!sharedFromGallery) videoFilePath.deleteSync();

      // Transcode while the user is still editing. A send then only has to
      // encrypt and hand over, which is short enough to survive the app being
      // closed straight after; the render is discarded if the editor ends up
      // drawing something on the clip.
      unawaitedRustCall(
        RustApi.prerenderMedia(mediaId: mediaId),
        'prerenderMedia',
      );
    }

    await _deInitVolumeControl();
    if (!mounted) return true;

    // Cached: a camera the editor closes, rather than suspends, forgets its lens.
    final initialCameraId =
        returnToCameraId ?? mc.selectedCameraDetails.cameraId;

    final shouldReturn =
        await Navigator.push(
              context,
              PageRouteBuilder(
                opaque: false,
                pageBuilder: (context, a1, a2) => ShareImageEditorView(
                  screenshotImage: screenshotImage,
                  hqImage: hqImage,
                  dualCameraInset: dualCameraInset,
                  sharedFromGallery: sharedFromGallery,
                  sendToGroup: widget.sendToGroup,
                  mediaFileService: mediaFileService,
                  mainCameraController: mc,
                  previewLink: mc.sharedLinkForPreview,
                  bottomBarHeight: widget.editorBottomBarHeight,
                ),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                      return child;
                    },
                transitionDuration: Duration.zero,
                reverseTransitionDuration: Duration.zero,
              ),
            )
            as bool?;
    if (mounted) {
      setState(() {
        mc.isSharePreviewIsShown = false;
        _showSelfieFlash = false;
      });
    }
    if (!mounted) return true;
    await initVolumeControl();
    // shouldReturn is null when the user used the back button
    if (shouldReturn != null && shouldReturn) {
      if (widget.sendToGroup == null) {
        HomeViewState.streamHomeViewPageIndex.add(0);
      } else if (mounted) {
        Navigator.pop(context);
      }
      return true;
    }
    await mc.selectCamera(
      initialCameraId,
      false,
    );
    return false;
  }

  bool get isFront =>
      mc.cameraController?.description.lensDirection ==
      CameraLensDirection.front;

  Future<void> onPanUpdate(dynamic details) async {
    if (details == null) {
      return;
    }
    if (mc.cameraController == null ||
        !mc.cameraController!.value.isInitialized) {
      return;
    }

    // Check if the finger moved over the lock button during video recording
    if (mc.isVideoRecording && !_videoRecordingLocked) {
      final lockContext = keyLockButton.currentContext;
      if (lockContext != null) {
        final lockRenderBox = lockContext.findRenderObject() as RenderBox?;
        if (lockRenderBox != null) {
          final lockLocalPosition = lockRenderBox.globalToLocal(
            // ignore: avoid_dynamic_calls
            details.globalPosition as Offset,
          );
          final lockRect = Rect.fromLTWH(
            0,
            0,
            lockRenderBox.size.width,
            lockRenderBox.size.height,
          );
          if (lockRect.contains(lockLocalPosition)) {
            setState(() {
              _videoRecordingLocked = true;
            });
            await HapticFeedback.heavyImpact();
          }
        }
      }
    }

    if (_pinchStartSpan != null) {
      // The pinch zooms meanwhile. Following it keeps the zoom from jumping
      // when this finger takes over again after the other one lifts.
      // ignore: avoid_dynamic_calls
      _basePanY = details.localPosition.dy as double;
      _baseScaleFactor = mc.selectedCameraDetails.scaleFactor;
      return;
    }

    setState(() {
      mc.selectedCameraDetails.scaleFactor =
          (_baseScaleFactor +
                  // ignore: avoid_dynamic_calls
                  (_basePanY - (details.localPosition.dy as double)) / 30)
              .clamp(1, mc.selectedCameraDetails.maxAvailableZoom);
    });
    try {
      if (mc.cameraController != null &&
          mc.cameraController!.value.isInitialized) {
        await mc.cameraController!.setZoomLevel(
          mc.selectedCameraDetails.scaleFactor,
        );
      }
    } on CameraException catch (e) {
      Log.warn('Failed to set zoom level: $e');
    }
    if (!userService.currentUser.hasZoomed) {
      await UserService.update((u) => u.hasZoomed = true);
    }
  }

  Future<void> pickMediaFromMemories() async {
    if (!mounted || mc.isSharePreviewIsShown || mc.isVideoRecording) return;
    setState(() {
      _galleryLoadedImageIsShown = true;
      mc.isSharePreviewIsShown = true;
    });
    String? path;
    try {
      await _deInitVolumeControl();
      if (!mounted) return;
      path = await Navigator.of(context).push<String>(
        MemoriesPickerView.route(
          title: context.lang.memoriesMenu,
          allowVideos: true,
        ),
      );
      if (!mounted || path == null) return;
      const imageExtensions = [
        '.png',
        '.jpg',
        '.jpeg',
        '.gif',
        '.webp',
        '.heic',
        '.heif',
        '.avif',
      ];

      File? videoFilePath;
      ScreenshotImageHelper? image;
      MediaType? mediaType;

      final lowerPath = path.toLowerCase();
      final isImage = imageExtensions.any(lowerPath.endsWith);
      if (isImage) {
        if (lowerPath.endsWith('.gif')) {
          mediaType = MediaType.gif;
        }
        image = ScreenshotImageHelper(
          imageBytesFuture: File(path).readAsBytes(),
        );
      } else {
        videoFilePath = File(path);
      }

      await pushMediaEditor(
        image,
        videoFilePath,
        sharedFromGallery: true,
        mediaType: mediaType,
      );
    } finally {
      // The editor works on its own copy, or has read the image by now.
      if (path != null) unawaited(CacheCleanupService.discardCopy(path));
      if (mounted) {
        setState(() {
          _galleryLoadedImageIsShown = false;
          mc.isSharePreviewIsShown = false;
        });
        await initVolumeControl();
      }
    }
  }

  /// How long this recording may run before the file stops being uploadable
  /// on the user's plan. Frozen when the recording starts so that the ring and
  /// the cut-off cannot drift apart if the plan or the camera changes midway.
  Duration get _maxVideoRecordingTime => VideoRecordingBudget.maxRecordingTime(
    plan: planFromString(userService.currentUser.subscriptionPlan),
    recordingSize: mc.cameraController?.value.previewSize,
    hasAudio: _hasAudioPermission,
  );

  Future<void> startVideoRecording() async {
    // The dual camera takes photos only.
    if (!mounted || mc.dualCameraEnabled) return;
    final controller = mc.cameraController;
    if (controller == null ||
        !mc.livePreview.value ||
        controller.value.isRecordingVideo ||
        mc.isVideoRecording) {
      return;
    }
    Log.breadcrumb('camera_recording_start', category: 'camera.lifecycle');
    setState(() {
      mc.isVideoRecording = true;
    });

    try {
      if (mc.selectedCameraDetails.isFlashOn) {
        await mc.setFlashMode(FlashMode.torch);
      }
      if (!mounted ||
          controller != mc.cameraController ||
          !mc.isVideoRecording) {
        return;
      }
      await controller.startVideoRecording();
      if (!mounted || controller != mc.cameraController) return;
      if (!mc.isVideoRecording) {
        // Released while the recorder was starting: that stop found nothing
        // recording yet and returned. Finish this short video the same way
        // instead of recording on until the time budget runs out.
        await stopVideoRecording(force: true);
        return;
      }
      final maxRecordingTime = _maxVideoRecordingTime;
      setState(() {
        _currentTime = clock.now();
        _videoRecordingStarted = _currentTime;
        _currentMaxRecordingTime = maxRecordingTime;
        mc.isVideoRecording = true;
      });
      _videoRecordingTimer = Timer.periodic(const Duration(milliseconds: 50), (
        timer,
      ) {
        final startedAt = _videoRecordingStarted;
        if (startedAt == null) {
          timer.cancel();
          _videoRecordingTimer = null;
          return;
        }
        setState(() {
          _currentTime = clock.now();
        });
        if (_currentTime.difference(startedAt) >= maxRecordingTime) {
          // The budget is spent, so this stop is not the user letting go of
          // the button: it has to go through even while recording is locked.
          unawaited(stopVideoRecording(force: true));
        }
      });
    } on CameraException catch (e) {
      if (!mounted || controller != mc.cameraController) return;
      setState(() {
        mc.isVideoRecording = false;
        _videoRecordingLocked = false;
      });
      _showCameraException(e);
      await _turnOffFlash();
    }
  }

  Future<void> stopVideoRecording({bool force = false}) async {
    // If recording is locked, only stop when explicitly forced (e.g. stop button tap)
    if (_videoRecordingLocked && !force) return;

    if (_videoRecordingTimer != null) {
      _videoRecordingTimer?.cancel();
      _videoRecordingTimer = null;
    }

    final startedAt = _videoRecordingStarted;
    // Taken here rather than after the recorder has been asked to stop: the
    // tail it flushes would otherwise read as recorded time and talk the
    // measured write rate down.
    final recordedFor = startedAt == null
        ? null
        : clock.now().difference(startedAt);
    final recordingSize = mc.cameraController?.value.previewSize;
    Log.breadcrumb(
      'camera_recording_stop',
      category: 'camera.lifecycle',
      data: {
        'duration_ms': recordedFor?.inMilliseconds,
        'locked': _videoRecordingLocked,
        'forced': force,
      },
    );

    await _turnOffFlash();
    if (!mounted) return;

    setState(() {
      _videoRecordingStarted = null;
      mc.isVideoRecording = false;
      _videoRecordingLocked = false;
    });

    if (mc.cameraController == null ||
        !mc.cameraController!.value.isRecordingVideo) {
      return;
    }

    setState(() {
      mc.isSharePreviewIsShown = true;
    });

    var previewPaused = false;
    try {
      final videoPath = await mc.cameraController?.stopVideoRecording();
      if (videoPath == null) return;
      await mc.cameraController?.pausePreview();
      previewPaused = true;
      final videoFile = File(videoPath.path);
      // Read before the editor takes the file over, and tell the budget what
      // this device really writes so the next recording is measured, not
      // estimated.
      if (recordedFor != null) {
        try {
          unawaited(
            VideoRecordingBudget.recordMeasurement(
              fileSizeInBytes: videoFile.statSync().size,
              duration: recordedFor,
              recordingSize: recordingSize,
            ),
          );
        } catch (e) {
          Log.warn('Could not measure the recorded video: $e');
        }
      }
      if (await pushMediaEditor(null, videoFile)) {
        return;
      }
    } on CameraException catch (e, stackTrace) {
      _showCameraException(e, stackTrace, 'stop_recording');
      return;
    } finally {
      // pushMediaEditor clears the guard as soon as the editor returns, so a
      // guard still set here means the editor never opened (failed writer,
      // missing media service, copy error). Resume the preview paused for it
      // and release the guard so the shutter and camera lifecycle work again.
      if (mounted && mc.isSharePreviewIsShown) {
        if (previewPaused) await _resumePreviewAfterFailedHandoff();
        if (mounted) setState(() => mc.isSharePreviewIsShown = false);
      }
    }
  }

  Future<void> _resumePreviewAfterFailedHandoff() async {
    try {
      await mc.cameraController?.resumePreview();
    } on CameraException catch (e, stackTrace) {
      // The controller may have been closed meanwhile; the next camera
      // selection starts a fresh preview anyway.
      Log.warn('Could not resume the camera preview', e, stackTrace);
    }
  }

  void _showCameraException(
    Object e, [
    StackTrace? stackTrace,
    String operation = 'start_recording',
  ]) {
    final camera = mc.cameraController;
    Log.error(
      'Camera operation failed',
      error: e,
      stackTrace: stackTrace,
      diagnostics: {
        'stage': operation,
        'initialized': camera?.value.isInitialized,
        'recording': camera?.value.isRecordingVideo,
        'streaming_images': camera?.value.isStreamingImages,
        'preview_paused': camera?.value.isPreviewPaused,
        'resolution': camera?.resolutionPreset.name,
        'lens': camera?.description.lensDirection.name,
        'lifecycle': WidgetsBinding.instance.lifecycleState?.name,
        'mounted': mounted,
      },
    );
    if (mounted) showSnackbar(context, 'Error: $e');
  }

  @override
  Widget build(BuildContext context) {
    // Raw pointer events take no part in the gesture arena: the pinch is
    // seen wherever the fingers land, while the swipe between the home pages,
    // tap to focus and the shutter keep their own gestures. Kept above every
    // branch below, so a rebuild mid-pinch does not lose its fingers.
    //
    // From the shutter until the editor is pushed, the picture is still being
    // captured and stored. A back gesture in that time would reach the home
    // route and close the app, so it is held back until the editor, with its
    // own back handling, is on top.
    //
    // With a filter on, going back takes it off first. A swipe from the very
    // edge of the screen is Android's back gesture and never gets to the row.
    return ValueListenableBuilder<FaceFilterType>(
      valueListenable: FaceFilterService.selected,
      builder: (context, _, child) {
        final takesFilterOff =
            widget.isVisible &&
            mc.faceFiltersAvailable &&
            mc.faceFilter != FaceFilterType.none &&
            !mc.isVideoRecording &&
            !mc.isSharePreviewIsShown;
        return PopScope(
          canPop: !mc.isSharePreviewIsShown && !takesFilterOff,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && takesFilterOff) _faceFilterController.turnOff();
          },
          child: child!,
        );
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPinchPointerDown,
        onPointerMove: _onPinchPointerMove,
        onPointerUp: _onPinchPointerGone,
        onPointerCancel: _onPinchPointerGone,
        child: ValueListenableBuilder<bool>(
          valueListenable: mc.pinchZoomActive,
          builder: (context, pinching, camera) => FaceFilterSwipeArea(
            controller: _faceFilterController,
            enabled: !pinching,
            child: camera!,
          ),
          child: _buildCamera(context),
        ),
      ),
    );
  }

  Widget _buildCamera(BuildContext context) {
    final startCamera =
        widget.isVisible &&
        !mc.cameraRunning &&
        !mc.initCameraStarted &&
        !mc.isSharePreviewIsShown;
    if (startCamera) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkAndInitCamera();
      });
    }
    // A suspended camera keeps its controls while it starts again.
    if (mc.selectedCameraDetails.cameraId >= AppEnvironment.cameras.length ||
        !mc.hasCamera) {
      return Container();
    }
    return StreamBuilder(
      stream: userService.onUserUpdated,
      builder: (context, asyncSnapshot) {
        void onZoomStart(DragStartDetails details) {
          setState(() {
            _basePanY = details.localPosition.dy;
            _baseScaleFactor = mc.selectedCameraDetails.scaleFactor;
          });
        }

        void onZoomEnd(DragEndDetails details) => stopVideoRecording();

        // With filters only up and down zooms: a pan would also take fast
        // swipes to the side that start on the shutter.
        final filters = mc.faceFiltersAvailable;
        return MediaViewSizingHelper.cameraEditor(
          bottomNavigation: const SizedBox.shrink(),
          child: GestureDetector(
            onPanStart: filters ? null : onZoomStart,
            onVerticalDragStart: filters ? onZoomStart : null,
            onLongPressMoveUpdate: onPanUpdate,
            onLongPressStart: (details) {
              setState(() {
                _basePanY = details.localPosition.dy;
                _baseScaleFactor = mc.selectedCameraDetails.scaleFactor;
              });
              // Get the position of the pointer
              final renderBox =
                  keyTriggerButton.currentContext!.findRenderObject()!
                      as RenderBox;
              final localPosition = renderBox.globalToLocal(
                details.globalPosition,
              );

              final containerRect = Rect.fromLTWH(
                0,
                0,
                renderBox.size.width,
                renderBox.size.height,
              );

              if (containerRect.contains(localPosition)) {
                startVideoRecording();
              }
            },
            onLongPressEnd: (a) {
              stopVideoRecording();
            },
            onPanEnd: filters ? null : onZoomEnd,
            onVerticalDragEnd: filters ? onZoomEnd : null,
            onPanUpdate: filters ? null : onPanUpdate,
            onVerticalDragUpdate: filters ? onPanUpdate : null,
            child: Stack(
              children: [
                if (_galleryLoadedImageIsShown)
                  Center(
                    child: SizedBox(
                      height: 60,
                      width: 60,
                      child: ThreeRotatingDots(
                        size: 40,
                        color: context.color.primary,
                      ),
                    ),
                  ),
                if (!mc.isSharePreviewIsShown &&
                    widget.sendToGroup != null &&
                    !mc.isVideoRecording)
                  ShowTitleText(
                    title: widget.sendToGroup!.groupName,
                    desc: context.lang.cameraPreviewSendTo,
                  ),
                if (!mc.isSharePreviewIsShown &&
                    mc.sharedLinkForPreview != null &&
                    mc.sharedLinkForPreview!.shouldGeneratePreview &&
                    !mc.isVideoRecording)
                  Positioned(
                    top: 50,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Chip(
                        label: Text(mc.sharedLinkForPreview!.url.host),
                        onDeleted: () {
                          mc.setSharedLinkForPreview(null);
                        },
                      ),
                    ),
                  ),
                if (!mc.isSharePreviewIsShown &&
                    !mc.isVideoRecording &&
                    !widget.hideControllers)
                  CameraTopActions(
                    selectedCameraDetails: mc.selectedCameraDetails,
                    hasAudioPermission: _hasAudioPermission,
                    dualCameraSupported: mc.dualCameraAvailable,
                    dualCameraOn: mc.dualCameraEnabled,
                    onToggleDualCamera: _toggleDualCamera,
                    onSwitchCamera: () async {
                      // The second dual photo is taken with the other camera.
                      if (mc.dualFirstShot != null) return;
                      if (mc.isDualCamera) {
                        mc.swapDualCameras();
                        return;
                      }
                      await mc.selectCamera(
                        (mc.selectedCameraDetails.cameraId + 1) % 2,
                        false,
                      );
                    },
                    onToggleFlash: () async {
                      final details = mc.selectedCameraDetails;
                      final enable = !details.isFlashOn;
                      final applied = await mc.setFlashMode(
                        enable ? FlashMode.always : FlashMode.off,
                      );
                      if (!mounted || details != mc.selectedCameraDetails) {
                        return;
                      }
                      setState(() => details.isFlashOn = enable && applied);
                    },
                    hqImagesOn: hqImagesEnabled(userService.currentUser),
                    onToggleHqImages: _toggleHqImages,
                    onRequestMicrophone: requestMicrophonePermission,
                  ),
                if (!mc.isSharePreviewIsShown && !widget.hideControllers)
                  CameraBottomControls(
                    mainController: mc,
                    faceFilterController: _faceFilterController,
                    isVideoRecording: mc.isVideoRecording,
                    videoRecordingLocked: _videoRecordingLocked,
                    keyTriggerButton: keyTriggerButton,
                    keyLockButton: keyLockButton,
                    onTakePicture: takePicture,
                    onPickFromMemories: pickMediaFromMemories,
                    updateScaleFactor: updateScaleFactor,
                    onStopVideoRecording: () => stopVideoRecording(force: true),
                  ),
                VideoRecordingTimer(
                  videoRecordingStarted: _videoRecordingStarted,
                  currentTime: _currentTime,
                  maxRecordingTime: _currentMaxRecordingTime,
                ),
                if (_showSelfieFlash) const CameraSelfieFlash(),
                if (mc.dualFirstShot?.image case final firstShot?)
                  _DualFirstShot(
                    image: firstShot,
                    onDiscard: _discardDualFirstShot,
                  ),
                CameraScannedOverlay(mainController: mc),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The dual camera's first photo, small in the top left corner where the
/// editor will put the second one, while the second photo is being framed.
/// A tap drops it to take the first photo again.
class _DualFirstShot extends StatelessWidget {
  const _DualFirstShot({required this.image, required this.onDiscard});

  final ui.Image image;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final width =
        MediaQuery.sizeOf(context).width *
        DualCameraPreviewView.insetWidthFactor;
    final radius = BorderRadius.circular(14);
    return Positioned(
      left: 12,
      top: 12,
      child: GestureDetector(
        onTap: onDiscard,
        child: Stack(
          children: [
            SizedBox(
              width: width,
              height: width * 16 / 9,
              child: ClipRRect(
                borderRadius: radius,
                child: RawImage(image: image, fit: BoxFit.cover),
              ),
            ),
            Positioned(
              top: 6,
              right: 6,
              child: MyIcon(
                MyIcons.closeRounded,
                size: 20,
                color: context.appColor(AppColor.mediaForeground),
                shadows: const [Shadow(blurRadius: 4)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

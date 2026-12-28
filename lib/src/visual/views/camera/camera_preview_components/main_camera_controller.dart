import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_android_camerax/camera_android_camerax.dart';
import 'package:camera_avfoundation/camera_avfoundation.dart';
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/protobuf/client/generated/qr.pb.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/services/memories/memory_importer.service.dart';
import 'package:twonly/src/services/passwordless_recovery.service.dart'
    show PasswordlessRecoveryService;
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/qr.utils.dart';
import 'package:twonly/src/visual/components/add_contact_sheet.comp.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/verification_failure_dialog.comp.dart';
import 'package:twonly/src/visual/components/verification_success_dialog.comp.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_view.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/dual_camera.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/painters/barcode_detector_painter.dart';

// Ordinary photos retain the rear camera's 1080p preview. Selfie previews
// use 720p.
ResolutionPreset cameraPreviewResolution(CameraLensDirection direction) =>
    direction == CameraLensDirection.front
    ? ResolutionPreset.high
    : ResolutionPreset.veryHigh;

/// What the camera plugins set on every camera before its first frame, so
/// no setting changes the picture after the preview shows.
///
/// Stabilization buys its steadiness with a margin of sensor pixels to warp
/// against, so it always narrows the field of view. On Android level2 maps
/// to Camera2's PREVIEW_STABILIZATION, which narrows the preview by the same
/// amount as the recording, so the viewfinder shows what gets sent; level1
/// is plain VIDEO_STABILIZATION_MODE_ON, which crops the recording alone and
/// leaves the preview wider than the result. On iOS level2 is AVFoundation's
/// `.cinematic`, which crops harder than the `.standard` level1 maps to
/// without matching the preview any better, so iOS stays where it was. Both
/// fall back down the levels, and finally to off, on a camera without the
/// mode.
void _configureCameraPlugins() {
  if (Platform.isIOS) {
    AVFoundationCamera.startupVideoStabilizationMode =
        VideoStabilizationMode.level1;
    AVFoundationCamera.startupCaptureOrientation = DeviceOrientation.portraitUp;
  } else if (Platform.isAndroid) {
    AndroidCameraCameraX.startupVideoStabilizationMode =
        VideoStabilizationMode.level2;
  }
}

CameraController _newCameraController(
  CameraDescription description,
  ResolutionPreset resolution, {
  required bool enableAudio,
}) => CameraController(
  description,
  resolution,
  enableAudio: enableAudio,
  imageFormatGroup: Platform.isAndroid
      ? ImageFormatGroup.nv21
      : ImageFormatGroup.bgra8888,
);

/// Stops or starts [controller]'s camera without disposing it. The camera
/// package has no such call; the bundled plugins do.
Future<void> _setPlatformCameraSuspended(
  CameraController controller, {
  required bool suspended,
}) async {
  final id = controller.cameraId;
  if (Platform.isIOS) {
    final plugin = AVFoundationCamera.registered;
    if (plugin == null) throw StateError('The iOS camera plugin is missing.');
    suspended ? await plugin.suspendCamera(id) : await plugin.resumeCamera(id);
  } else if (Platform.isAndroid) {
    final plugin = AndroidCameraCameraX.registered;
    if (plugin == null) {
      throw StateError('The Android camera plugin is missing.');
    }
    suspended ? await plugin.suspendCamera(id) : await plugin.resumeCamera(id);
  } else {
    throw UnsupportedError('No camera to suspend on this platform.');
  }
}

/// The back camera opened during app startup, before any camera view
/// exists, and what it was opened with.
typedef _PrewarmedCamera = ({
  CameraController controller,
  bool enableAudio,
  bool highResolutionStills,
});

/// CameraX can already have released its surface when the route closes,
/// even if Dart still considers the controller initialized. The bundled
/// plugin still unbinds the camera before reporting that, so the error only
/// says the surface was gone, not that the camera is left running.
Future<void> disposeCameraController(CameraController controller) async {
  final initialized = controller.value.isInitialized;
  try {
    await controller.dispose();
  } on PlatformException catch (error, stackTrace) {
    if (error.code != 'IllegalStateException' ||
        !(error.message ?? '').contains(
          'releaseFlutterSurfaceTexture() cannot be called if the flutterSurfaceProducer',
        )) {
      rethrow;
    }
    // Kept in later reports: the camera owner handoff should make this rare
    // for an initialized camera.
    Log.breadcrumb(
      'camera_surface_missing',
      category: 'camera.lifecycle',
      data: {'initialized': initialized},
    );
    Log.warn(
      'Camera preview surface was already absent during cleanup',
      error,
      stackTrace,
    );
  }
}

class PreviewLink {
  const PreviewLink({
    required this.url,
    required this.shouldGeneratePreview,
  });

  final Uri url;
  final bool shouldGeneratePreview;
}

class ScannedVerifiedContact {
  ScannedVerifiedContact({required this.contact, required this.verificationOk});
  Contact contact;
  bool verificationOk;
}

class ScannedNewProfile {
  ScannedNewProfile({required this.profile, this.isLoading = false});
  PublicProfile profile;
  bool isLoading;
}

class MainCameraController {
  void Function()? setState;
  void Function(Contact contact)? onVerificationSuccessDismissed;
  CameraController? cameraController;
  ScreenshotController screenshotController = ScreenshotController();
  SelectedCameraDetails selectedCameraDetails = SelectedCameraDetails();
  bool initCameraStarted = false;
  Map<int, ScannedVerifiedContact> contactsVerified = {};
  Map<int, ScannedNewProfile> scannedNewProfiles = {};
  final Set<String> _handledProfileLinks = {};
  String? scannedUrl;
  GlobalKey zoomButtonKey = GlobalKey();
  GlobalKey cameraPreviewKey = GlobalKey();

  bool _isSharePreviewIsShown = false;
  bool get isSharePreviewIsShown => _isSharePreviewIsShown;
  set isSharePreviewIsShown(bool value) {
    if (_isSharePreviewIsShown == value) return;
    _isSharePreviewIsShown = value;
    setState?.call();
  }

  bool isVideoRecording = false;

  /// The face filter on this camera's preview, photos and videos.
  FaceFilterType faceFilter = FaceFilterType.none;

  /// Whether filters can be chosen: not with the dual camera, whose pictures
  /// come another way.
  bool get faceFiltersAvailable =>
      FaceFilterService.isAvailable && !dualCameraEnabled;

  /// Does not rebuild the camera view: the row of filters shows the change
  /// itself, while it is still moving.
  void selectFaceFilter(FaceFilterType filter) {
    faceFilter = filter;
    unawaited(FaceFilterService.select(filter));
  }

  /// Whether the user switched the dual camera on. It is for one photo only:
  /// closing the camera, as the editor and leaving the camera page do, turns
  /// it off again.
  bool dualCameraEnabled = false;

  /// Whether this device can run both cameras at once, once known. Without
  /// it the dual camera shows one camera at a time and takes the two photos
  /// one after the other.
  bool liveDualCameraSupported = false;

  /// Whether the dual camera can be offered: the device has a back and a
  /// front camera.
  bool get dualCameraAvailable =>
      AppEnvironment.cameras.any(
        (camera) => camera.lensDirection == CameraLensDirection.back,
      ) &&
      AppEnvironment.cameras.any(
        (camera) => camera.lensDirection == CameraLensDirection.front,
      );

  /// Both cameras' previews while the live dual camera runs. The single
  /// camera's [cameraController] is null meanwhile.
  DualCameraPreview? dualCameraPreview;
  bool get isDualCamera => dualCameraPreview != null;

  /// The dual camera's first photo, from the shutter's first press, while
  /// the other camera is shown for the second press.
  ScreenshotImageHelper? dualFirstShot;

  /// The camera the first photo was taken with, to return to.
  int? dualFirstCameraId;

  /// Whether a camera is open, single or dual. A suspended camera counts:
  /// its controls stay up while it starts again.
  bool get hasCamera => cameraController != null || dualCameraPreview != null;

  /// Whether a camera is set up, single or dual, so it can be zoomed.
  bool get showsCamera =>
      isDualCamera || cameraController?.value.isInitialized == true;

  /// Whether the camera runs, rather than being closed or suspended.
  bool get cameraRunning => hasCamera && !_suspended;

  /// Whether the preview shows live frames. False while the camera starts,
  /// switches lenses or is suspended.
  final ValueNotifier<bool> livePreview = ValueNotifier(false);

  /// Whether [cameraController] was stopped by [suspendCamera]. The next
  /// [selectCamera] starts it again.
  bool _suspended = false;

  /// Waits until the preview is live, for at most [timeout]. A photo taken
  /// before is a screenshot of a stale or empty preview.
  Future<bool> waitForLivePreview({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (livePreview.value) return true;
    final live = Completer<bool>();
    void listener() {
      if (livePreview.value && !live.isCompleted) live.complete(true);
    }

    livePreview.addListener(listener);
    try {
      return await live.future.timeout(timeout, onTimeout: () => false);
    } finally {
      livePreview.removeListener(listener);
    }
  }

  /// The back camera opened during startup and not yet taken over.
  static Future<_PrewarmedCamera?>? _prewarmed;

  /// How long a camera opened during startup waits to be taken over, as
  /// when the app opened on another page, before it is closed again.
  static const _prewarmTimeout = Duration(seconds: 5);

  /// Opens the back camera while the app is still starting, ahead of the
  /// camera view, which then takes it over. Only for an app opening on the
  /// camera, in the foreground, with the camera permission.
  static void prewarmCamera({required bool highResolutionStills}) {
    if (_prewarmed != null || !(Platform.isIOS || Platform.isAndroid)) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != AppLifecycleState.resumed) {
      // iOS also launches the app ahead of time in the background, where
      // the camera cannot run.
      Log.info('Camera not prewarmed while the app is $lifecycle');
      return;
    }
    final prewarmed = _runCameraOperation(
      () => _openPrewarmedCamera(highResolutionStills),
    );
    _prewarmed = prewarmed;
    Timer(_prewarmTimeout, () {
      if (identical(_prewarmed, prewarmed)) unawaited(dropPrewarmedCamera());
    });
  }

  static Future<_PrewarmedCamera?> _openPrewarmedCamera(
    bool highResolutionStills,
  ) async {
    final started = Stopwatch()..start();
    try {
      if (!await Permission.camera.isGranted) return null;
      final enableAudio = await Permission.microphone.isGranted;
      if (AppEnvironment.cameras.isEmpty) {
        AppEnvironment.cameras = await availableCameras();
      }
      final description = AppEnvironment.cameras
          .where((camera) => camera.lensDirection == CameraLensDirection.back)
          .firstOrNull;
      if (description == null) return null;
      if (Platform.isAndroid) {
        AndroidCameraCameraX.highResolutionStills = highResolutionStills;
      }
      await FaceFilterService.prepare();
      _configureCameraPlugins();
      final controller = _newCameraController(
        description,
        cameraPreviewResolution(description.lensDirection),
        enableAudio: enableAudio,
      );
      try {
        await controller.initialize();
      } on Object {
        await disposeCameraController(controller);
        rethrow;
      }
      Log.breadcrumb(
        'camera_prewarmed',
        category: 'camera.lifecycle',
        data: {'elapsed_ms': started.elapsedMilliseconds},
      );
      return (
        controller: controller,
        enableAudio: enableAudio,
        highResolutionStills: highResolutionStills,
      );
    } on Object catch (error, stackTrace) {
      // The camera view opens the camera itself then.
      Log.warn('Could not prewarm the camera', error, stackTrace);
      return null;
    }
  }

  /// Closes the camera opened during startup if nothing took it over, as
  /// when the app opened on another page.
  static Future<void> dropPrewarmedCamera() =>
      _runCameraOperation(_disposePrewarmedCamera);

  /// Must run as a camera operation.
  static Future<void> _disposePrewarmedCamera() async {
    final prewarmed = _prewarmed;
    _prewarmed = null;
    final camera = await prewarmed;
    if (camera != null) await disposeCameraController(camera.controller);
  }

  /// The camera opened during startup, if it was opened like the one asked
  /// for. Otherwise it is closed and null is returned. Must run as a camera
  /// operation.
  static Future<CameraController?> _takePrewarmedCamera({
    required CameraDescription description,
    required ResolutionPreset resolution,
    required bool enableAudio,
    required bool highResolutionStills,
  }) async {
    final prewarmed = _prewarmed;
    if (prewarmed == null) return null;
    _prewarmed = null;
    final camera = await prewarmed;
    if (camera == null) return null;
    final controller = camera.controller;
    if (controller.value.isInitialized &&
        controller.description == description &&
        controller.resolutionPreset == resolution &&
        camera.enableAudio == enableAudio &&
        camera.highResolutionStills == highResolutionStills) {
      return controller;
    }
    await disposeCameraController(controller);
    return null;
  }

  /// Whether the selfie fills the screen and the back camera is the inset.
  bool dualFrontIsMain = false;

  /// The zoom of the dual camera's inset, for when it fills the screen. The
  /// large camera's zoom is in [selectedCameraDetails], like a single one's.
  double _dualInsetScale = 1;

  /// The inset camera's box, to tell a tap on it.
  GlobalKey dualInsetKey = GlobalKey();

  /// When a tap on the inset last swapped the cameras. The taps of a double
  /// tap on the inset swap only once.
  DateTime? _lastInsetSwap;

  /// Called when the dual camera could not start, or stopped on its own, and
  /// the single camera took over.
  void Function()? onDualCameraFailed;

  Future<void> loadDualCameraSupport() async {
    final supported = await DualCamera.isSupported();
    if (supported == liveDualCameraSupported) return;
    liveDualCameraSupported = supported;
    setState?.call();
  }

  /// Switches between the dual and the single camera. Ignored while a camera
  /// is being opened or a video records.
  Future<void> setDualCameraEnabled(bool enabled) async {
    if (dualCameraEnabled == enabled || initCameraStarted || isVideoRecording) {
      return;
    }
    dualCameraEnabled = enabled;
    dualFrontIsMain = false;
    if (enabled) selectFaceFilter(FaceFilterType.none);
    // The dual camera takes its photos from the preview, without the flash.
    if (enabled && selectedCameraDetails.isFlashOn) {
      selectedCameraDetails.isFlashOn = false;
      await setFlashMode(FlashMode.off);
    }
    setState?.call();
    // One camera at a time needs no other camera setup.
    if (!liveDualCameraSupported) return;
    await selectCamera(selectedCameraDetails.cameraId, false);
  }

  /// The camera facing the other way from the one shown, for the second
  /// photo of the dual camera taken one camera at a time.
  int? get otherLensCameraId {
    final shown = cameraController?.description.lensDirection;
    if (shown == null) return null;
    final wanted = shown == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;
    final index = AppEnvironment.cameras.indexWhere(
      (camera) => camera.lensDirection == wanted,
    );
    return index < 0 ? null : index;
  }

  /// Whether the user may swap or switch the cameras: not between the dual
  /// camera's two photos, as the second is taken with the other camera.
  bool get _canSwitchCameras => dualFirstShot == null;

  /// Swaps which camera fills the screen while the dual camera runs.
  void swapDualCameras() {
    if (!isDualCamera) return;
    dualFrontIsMain = !dualFrontIsMain;
    // Each camera keeps its own zoom.
    final scale = _dualInsetScale;
    _dualInsetScale = selectedCameraDetails.scaleFactor;
    _showDualZoom(scale);
    setState?.call();
  }

  /// Offers the zoom of the dual camera's large picture, now at [scale].
  void _showDualZoom(double scale) {
    final preview = dualCameraPreview;
    if (preview == null) return;
    final main = dualFrontIsMain ? preview.front : preview.back;
    selectedCameraDetails
      ..minAvailableZoom = main.minZoom
      ..maxAvailableZoom = main.maxZoom
      ..isZoomAble = main.maxZoom != main.minZoom
      ..scaleFactor = scale;
  }

  /// Zooms the camera that fills the screen, single or dual.
  Future<void> setZoomLevel(double level) async {
    if (isDualCamera) {
      return DualCamera.setZoom(front: dualFrontIsMain, level: level);
    }
    final controller = cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    await controller.setZoomLevel(level);
  }

  Future<void> _startDualCamera(int sessionId) async {
    if (dualCameraPreview != null) return;
    // iOS runs one capture session with cameras at a time.
    await _disposePrewarmedCamera();
    final controllerToDispose = cameraController;
    if (controllerToDispose != null) {
      cameraController = null;
      livePreview.value = false;
      setState?.call();
      await _settlePendingStill();
      try {
        if (controllerToDispose.value.isStreamingImages) {
          await controllerToDispose.stopImageStream();
        }
      } catch (e) {
        Log.warn('Could not stop image stream before the dual camera: $e');
      } finally {
        await disposeCameraController(controllerToDispose);
      }
      if (sessionId != _cameraSessionId) return;
    }
    qrCodePain = null;
    focusPointOffset = null;
    Log.breadcrumb('dual_camera_start', category: 'camera.lifecycle');
    DualCamera.onError = _onDualCameraError;
    try {
      final preview = await DualCamera.start();
      if (sessionId != _cameraSessionId) {
        await DualCamera.stop();
        return;
      }
      dualCameraPreview = preview;
      livePreview.value = true;
      selectedCameraDetails.cameraLoaded = true;
      // Both cameras start at 1x.
      _dualInsetScale = 1;
      _showDualZoom(1);
      setState?.call();
    } catch (error, stackTrace) {
      // Any failure falls back to the single camera rather than leaving the
      // camera page empty.
      Log.warn(
        'Could not start the dual camera, using one camera',
        error,
        stackTrace,
      );
      dualCameraEnabled = false;
      onDualCameraFailed?.call();
      if (sessionId != _cameraSessionId) return;
      await _selectCamera(selectedCameraDetails.cameraId, false, sessionId);
    }
  }

  Future<void> _stopDualCamera() async {
    if (dualCameraPreview == null) return;
    dualCameraPreview = null;
    livePreview.value = false;
    // The zoom was the dual camera's; the single one starts at 1x.
    selectedCameraDetails
      ..isZoomAble = false
      ..scaleFactor = 1;
    setState?.call();
    // Let the textures leave the widget tree before they are released.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await DualCamera.stop();
  }

  void _onDualCameraError(String message) {
    if (dualCameraPreview == null) return;
    Log.warn('The dual camera stopped: $message');
    dualCameraEnabled = false;
    onDualCameraFailed?.call();
    unawaited(selectCamera(selectedCameraDetails.cameraId, false));
  }

  /// True while two or more fingers rest on the camera for a pinch zoom. The
  /// home view stops its page swipe for that time, so a pinch never slides
  /// over to the chats or the memories.
  final ValueNotifier<bool> pinchZoomActive = ValueNotifier(false);

  /// Set by the home view while its pages slide, so no frame is decoded for
  /// QR codes during a swipe. Codes are only shown on the settled camera page.
  ///
  /// The image stream stops meanwhile: the plugin copies every analysis frame
  /// to Dart before the scanner can skip it, which cost the UI isolate
  /// several messages per camera frame during the swipe to the chats and
  /// until the camera closed.
  bool get qrScanningPaused => _qrScanningPaused;
  bool _qrScanningPaused = false;
  set qrScanningPaused(bool paused) {
    if (_qrScanningPaused == paused) return;
    _qrScanningPaused = paused;
    final sessionId = _cameraSessionId;
    unawaited(
      _runCameraOperation(() async {
        final controller = cameraController;
        if (sessionId != _cameraSessionId ||
            controller == null ||
            _suspended ||
            !controller.value.isInitialized ||
            isVideoRecording ||
            controller.description.lensDirection == CameraLensDirection.front) {
          return;
        }
        final stream = !_qrScanningPaused;
        if (controller.value.isStreamingImages == stream) return;
        try {
          if (stream) {
            await controller.startImageStream(_processCameraImage);
          } else {
            await controller.stopImageStream();
          }
        } on CameraException catch (e) {
          Log.warn('Could not ${stream ? 'resume' : 'pause'} QR scanning: $e');
        }
      }),
    );
  }

  DateTime? timeSharedLinkWasSetWithQr;

  PreviewLink? sharedLinkForPreview;

  void setSharedLinkForPreview(Uri? url, {bool generatePreview = true}) {
    sharedLinkForPreview = url == null
        ? null
        : PreviewLink(url: url, shouldGeneratePreview: generatePreview);
    setState?.call();
  }

  /// The camera's own photo for an HQ image, while it is being taken.
  /// Disposing the controller would abort it, so closing the camera waits.
  Future<XFile?>? _pendingStill;

  /// Whether the Android camera was created for full-resolution photos.
  /// CameraX fixes the photo size when the camera is created, so switching
  /// HQ images on or off has to create it again.
  bool _stillsAreHighResolution = false;

  /// Starts taking the camera's own photo, at the full still resolution the
  /// camera was set up with. Completes with null when the camera cannot take
  /// one; the caller keeps its preview screenshot then.
  Future<XFile?> takeStill() {
    final controller = cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return Future.value();
    }
    final started = Stopwatch()..start();
    final still = controller.takePicture().then<XFile?>(
      (file) {
        Log.info('Took HQ still in ${started.elapsedMilliseconds} ms');
        return file;
      },
      onError: (Object error, StackTrace stackTrace) {
        Log.warn('Could not take HQ still', error, stackTrace);
        return null;
      },
    );
    _pendingStill = still;
    unawaited(
      still.whenComplete(() {
        if (identical(_pendingStill, still)) _pendingStill = null;
      }),
    );
    return still;
  }

  /// Waits until a photo being taken is in, so the controller can go.
  Future<void> _settlePendingStill() async {
    final still = _pendingStill;
    if (still == null) return;
    await still.timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  void onImageSend() {
    scannedUrl = null;
    setState?.call();
  }

  final BarcodeScanner _barcodeScanner = BarcodeScanner();
  bool _isBusy = false;
  CustomPaint? qrCodePain;
  Color? scanHighlightColor;
  Offset? focusPointOffset;

  // CameraX shares one native camera across controllers. Keep initialization,
  // lens changes and disposal ordered, including across camera views.
  static MainCameraController? _cameraOwner;
  static Future<void> _cameraOperations = Future<void>.value();

  static Future<T> _runCameraOperation<T>(Future<T> Function() operation) {
    final result = _cameraOperations.then((_) => operation());
    // A failed operation must not prevent subsequent cleanup or reopening.
    _cameraOperations = result.then<void>((_) {}, onError: (Object error) {});
    return result;
  }

  int _cameraSessionId = 0;
  DateTime? _lastBarcodeFrame;

  Future<bool> setFlashMode(FlashMode mode) async {
    final controller = cameraController;
    if (controller == null) return false;
    try {
      await controller.setFlashMode(mode);
      return controller == cameraController;
    } on CameraException catch (error) {
      // AVFoundation checks flash and torch support separately. A camera
      // that accepted flash for stills may lack a torch for video.
      if (error.code != 'setFlashModeFailed') rethrow;
      if (controller == cameraController && mode != FlashMode.off) {
        selectedCameraDetails.isFlashOn = false;
        setState?.call();
      }
      Log.info('Camera flash mode $mode unavailable: $error');
      return false;
    }
  }

  Future<void> closeCamera() async {
    if (_cameraOwner == this) _cameraOwner = null;
    Log.breadcrumb(
      'camera_close',
      category: 'camera.lifecycle',
      data: {
        'initialized': cameraController?.value.isInitialized,
        'recording': cameraController?.value.isRecordingVideo,
      },
    );
    _cameraSessionId++;
    _resetPerVisitState();
    isVideoRecording = false;
    final cameraControllerTemp = cameraController;
    cameraController = null;
    _suspended = false;
    livePreview.value = false;
    final dualCameraWasRunning = dualCameraPreview != null;
    dualCameraPreview = null;
    final disposal = _runCameraOperation(() async {
      // Let the preview leave the widget tree before disposing its controller.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (dualCameraWasRunning) await DualCamera.stop();
      if (cameraControllerTemp == null) return;
      await _settlePendingStill();
      try {
        if (cameraControllerTemp.value.isStreamingImages) {
          await cameraControllerTemp.stopImageStream();
        }
      } catch (e) {
        Log.warn('Could not stop image stream while closing camera: $e');
      } finally {
        await disposeCameraController(cameraControllerTemp);
      }
    });
    initCameraStarted = false;
    selectedCameraDetails = SelectedCameraDetails();
    setState?.call();
    await disposal;
  }

  /// What a visit of the camera page leaves behind, cleared when it is left.
  void _resetPerVisitState() {
    contactsVerified = {};
    scannedNewProfiles = {};
    scannedUrl = null;
    qrCodePain = null;
    focusPointOffset = null;
    // The dual camera is for one photo, or until the camera page is left.
    dualCameraEnabled = false;
    dualFrontIsMain = false;
    dualFirstShot = null;
    dualFirstCameraId = null;
  }

  /// Stops the camera but keeps it set up, so [selectCamera] only has to
  /// start it again, in a fraction of the time it takes to create it. For
  /// leaving the camera page or the app. The lens and zoom stay as they were.
  ///
  /// The dual camera, a recording, and a camera still being opened are
  /// closed instead.
  Future<void> suspendCamera() async {
    if (_suspended) return;
    final controller = cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        dualCameraPreview != null ||
        isVideoRecording ||
        controller.value.isRecordingVideo ||
        initCameraStarted && !livePreview.value) {
      return closeCamera();
    }
    Log.breadcrumb('camera_suspend', category: 'camera.lifecycle');
    final sessionId = ++_cameraSessionId;
    _suspended = true;
    livePreview.value = false;
    initCameraStarted = false;
    _resetPerVisitState();
    setState?.call();
    await _runCameraOperation(() async {
      // A newer start or close took over; it handles the camera.
      if (sessionId != _cameraSessionId) return;
      // An interrupted lens switch may have replaced the controller.
      final current = cameraController;
      if (current == null || !current.value.isInitialized) {
        _suspended = false;
        return;
      }
      final started = Stopwatch()..start();
      try {
        await _settlePendingStill();
        if (current.value.isStreamingImages) await current.stopImageStream();
        await _setPlatformCameraSuspended(current, suspended: true);
        Log.breadcrumb(
          'camera_suspended',
          category: 'camera.lifecycle',
          data: {'elapsed_ms': started.elapsedMilliseconds},
        );
      } on Object catch (error, stackTrace) {
        Log.warn('Could not suspend the camera, closing it', error, stackTrace);
        if (cameraController == current) {
          cameraController = null;
          _suspended = false;
          selectedCameraDetails = SelectedCameraDetails();
        }
        await disposeCameraController(current);
        setState?.call();
      }
    });
  }

  Future<void> selectCamera(int sCameraId, bool init) async {
    if (initCameraStarted) return;
    initCameraStarted = true;
    final sessionId = ++_cameraSessionId;

    // CameraX.dispose releases the current preview regardless of camera ID.
    // Close the previous route before a new controller can replace its preview.
    final previous = _cameraOwner;
    _cameraOwner = this;
    try {
      if (previous != null && previous != this) {
        await previous.closeCamera();
      }
      if (sessionId != _cameraSessionId) return;
      await _runCameraOperation(() async {
        if (sessionId != _cameraSessionId) return;
        await _selectCamera(sCameraId, init, sessionId);
      });
    } finally {
      if (sessionId == _cameraSessionId) {
        initCameraStarted = false;
        setState?.call();
      }
    }
  }

  Future<void> _selectCamera(int sCameraId, bool init, int sessionId) async {
    // Start checking microphone permission concurrently
    final micPermissionFuture = Permission.microphone.isGranted;

    try {
      if (AppEnvironment.cameras.isEmpty) {
        AppEnvironment.cameras = await availableCameras();
        if (sessionId != _cameraSessionId) return;
      }
    } catch (e) {
      Log.error('Error querying available cameras: $e');
      setState?.call();
      return;
    }

    if (dualCameraEnabled && !isVideoRecording && liveDualCameraSupported) {
      // Closes a suspended single camera like a running one.
      _suspended = false;
      await _startDualCamera(sessionId);
      return;
    }
    await _stopDualCamera();
    if (sessionId != _cameraSessionId) return;

    var cameraId = sCameraId;
    if (cameraId >= AppEnvironment.cameras.length) {
      Log.warn(
        'Trying to select a non existing camera $cameraId >= ${AppEnvironment.cameras.length}',
      );
      setState?.call();
      return;
    }

    if (init) {
      for (; cameraId < AppEnvironment.cameras.length; cameraId++) {
        if (AppEnvironment.cameras[cameraId].lensDirection ==
            CameraLensDirection.back) {
          break;
        }
      }
      if (cameraId >= AppEnvironment.cameras.length) {
        cameraId = sCameraId;
      }
    }

    final description = AppEnvironment.cameras[cameraId];
    selectedCameraDetails.isZoomAble = false;
    _lastBarcodeFrame = null;
    // Preserve an active recording's preset when switching lenses. Recreating
    // its controller just to lower the selfie preview would end the video.
    final resolution = isVideoRecording && cameraController != null
        ? cameraController!.resolutionPreset
        : cameraPreviewResolution(description.lensDirection);
    final highResolutionStills =
        Platform.isAndroid && hqImagesEnabled(userService.currentUser);
    await FaceFilterService.prepare();
    if (sessionId != _cameraSessionId) return;
    if (!faceFiltersAvailable) faceFilter = FaceFilterType.none;

    if (_suspended) {
      _suspended = false;
      final suspended = cameraController;
      // Only the very camera asked for is started again. Any other one is
      // replaced by a new camera: a stopped one cannot switch lenses.
      if (suspended != null &&
          suspended.value.isInitialized &&
          suspended.description == description &&
          suspended.resolutionPreset == resolution &&
          highResolutionStills == _stillsAreHighResolution) {
        await FaceFilterService.select(faceFilter);
        await _resumeSuspendedCamera(suspended);
        if (sessionId != _cameraSessionId) return;
      } else if (suspended != null) {
        cameraController = null;
        setState?.call();
        await disposeCameraController(suspended);
        if (sessionId != _cameraSessionId) return;
      }
    }

    final currentController = cameraController;
    if (currentController == null ||
        !currentController.value.isInitialized ||
        currentController.resolutionPreset != resolution ||
        (!isVideoRecording &&
            highResolutionStills != _stillsAreHighResolution)) {
      final controllerToDispose = cameraController;
      cameraController = null;
      livePreview.value = false;
      setState?.call();
      if (controllerToDispose != null) {
        await _settlePendingStill();
        await disposeCameraController(controllerToDispose);
        if (sessionId != _cameraSessionId) return;
      }

      final hasMic = await micPermissionFuture;
      if (sessionId != _cameraSessionId) return;

      // The camera has to be set up for full-resolution photos before it
      // is created. iOS always allows them.
      if (Platform.isAndroid) {
        AndroidCameraCameraX.highResolutionStills = highResolutionStills;
        _stillsAreHighResolution = highResolutionStills;
      }
      _configureCameraPlugins();

      final prewarmed = await _takePrewarmedCamera(
        description: description,
        resolution: resolution,
        enableAudio: hasMic,
        highResolutionStills: highResolutionStills,
      );
      await FaceFilterService.select(faceFilter);
      var controller =
          prewarmed ??
          _newCameraController(description, resolution, enableAudio: hasMic);

      var assignedToGlobal = false;
      var stage = 'initialize';
      final started = Stopwatch()..start();
      Log.breadcrumb(
        'camera_setup_started',
        category: 'camera.lifecycle',
        data: {
          'lens': controller.description.lensDirection.name,
          'resolution': resolution.name,
          'audio_enabled': hasMic,
          'prewarmed': prewarmed != null,
        },
      );
      try {
        if (!controller.value.isInitialized) {
          try {
            await controller.initialize();
          } on CameraException catch (e) {
            // If specific image format is unsupported on this hardware, fallback to default format
            Log.warn(
              'Initial camera format initialization failed ($e), trying fallback format...',
            );
            await disposeCameraController(controller);
            stage = 'initialize_fallback';
            controller = CameraController(
              description,
              resolution,
              enableAudio: hasMic,
            );
            await controller.initialize();
          }
        }

        if (sessionId != _cameraSessionId) {
          await disposeCameraController(controller);
          return;
        }

        if (!controller.value.isInitialized) {
          throw CameraException(
            'Uninitialized CameraController',
            'CameraController was not initialized after initialize() completed.',
          );
        }

        // The plugins set the stabilization and the orientation before the
        // first frame, and initialize completes with that frame, so the
        // preview shows right away. The rest is set up while it shows.
        // Superseded from here on, the camera is left to whoever closed or
        // suspended it.
        cameraController = controller;
        assignedToGlobal = true;
        livePreview.value = true;
        setState?.call();
        Log.breadcrumb(
          'camera_setup_finished',
          category: 'camera.lifecycle',
          data: {
            'elapsed_ms': started.elapsedMilliseconds,
            'prewarmed': prewarmed != null,
          },
        );

        if (controller.description.lensDirection != CameraLensDirection.front &&
            !_qrScanningPaused) {
          stage = 'start_image_stream';
          await controller.startImageStream(_processCameraImage);
        }
        if (sessionId != _cameraSessionId) return;

        // A new camera starts at 1x.
        if (selectedCameraDetails.scaleFactor != 1) {
          stage = 'set_zoom';
          await controller.setZoomLevel(selectedCameraDetails.scaleFactor);
          if (sessionId != _cameraSessionId) return;
        }
      } catch (e, stackTrace) {
        if (e is CameraException) {
          Log.warn(
            'Camera initialization failed at $stage after ${started.elapsedMilliseconds}ms',
            e,
            stackTrace,
          );
        } else {
          Log.error(
            'Error initializing camera',
            error: e,
            stackTrace: stackTrace,
            diagnostics: {
              'stage': stage,
              'lens': controller.description.lensDirection.name,
              'resolution': resolution.name,
              'audio_enabled': hasMic,
              'initialized': controller.value.isInitialized,
              'session_current': sessionId == _cameraSessionId,
              'elapsed_ms': started.elapsedMilliseconds,
            },
          );
        }
        if (assignedToGlobal && cameraController == controller) {
          cameraController = null;
          livePreview.value = false;
        }
        await disposeCameraController(controller);
        setState?.call();
        return;
      }
    } else if (currentController.description != description) {
      // Another lens of the same preset. Not while recording: the preview
      // stays up then, as the plugin keeps showing the old lens until the
      // new one has a frame.
      final hidePreview = !isVideoRecording;
      try {
        if (!isVideoRecording && currentController.value.isStreamingImages) {
          try {
            await currentController.stopImageStream();
          } catch (e) {
            Log.warn('Could not stop image stream: $e');
          }
        }
        if (sessionId != _cameraSessionId) return;

        if (hidePreview) {
          livePreview.value = false;
          setState?.call();
        }

        selectedCameraDetails.scaleFactor = 1;

        await currentController.setZoomLevel(1);
        if (sessionId != _cameraSessionId) return;

        await currentController.setDescription(description);
        if (sessionId != _cameraSessionId) return;
        // The new camera's preview runs, also when the old one's was paused
        // for a photo; the Dart side still counts it as paused.
        if (currentController.value.isPreviewPaused) {
          await currentController.resumePreview();
          if (sessionId != _cameraSessionId) return;
        }
        if (hidePreview) livePreview.value = true;

        if (!isVideoRecording &&
            !_qrScanningPaused &&
            currentController.description.lensDirection !=
                CameraLensDirection.front) {
          await currentController.startImageStream(_processCameraImage);
        }
      } catch (e) {
        if (e is CameraException) {
          Log.warn('Camera description switch failed (CameraException): $e');
        } else {
          Log.error('Error switching camera description: $e');
        }
        if (hidePreview && cameraController == currentController) {
          livePreview.value = currentController.value.isInitialized;
        }
        return;
      }
    } else {
      // The camera already shows this lens: it was resumed, or the preview
      // was paused for a photo the user went back from.
      try {
        if (currentController.value.isPreviewPaused) {
          await currentController.resumePreview();
          if (sessionId != _cameraSessionId) return;
        }
        livePreview.value = true;
        if (!isVideoRecording &&
            !_qrScanningPaused &&
            !currentController.value.isStreamingImages &&
            currentController.description.lensDirection !=
                CameraLensDirection.front) {
          await currentController.startImageStream(_processCameraImage);
          if (sessionId != _cameraSessionId) return;
        }
        // A resumed camera starts at 1x again on Android.
        await currentController.setZoomLevel(
          selectedCameraDetails.scaleFactor,
        );
      } on CameraException catch (e) {
        Log.warn('Could not continue the camera: $e');
      }
    }

    if (sessionId != _cameraSessionId) return;
    final controller = cameraController;
    if (controller == null) {
      return;
    }

    try {
      await controller.lockCaptureOrientation(
        DeviceOrientation.portraitUp,
      );
      if (sessionId != _cameraSessionId) return;

      await setFlashMode(
        selectedCameraDetails.isFlashOn ? FlashMode.always : FlashMode.off,
      );
      if (sessionId != _cameraSessionId) return;

      selectedCameraDetails.maxAvailableZoom = await controller
          .getMaxZoomLevel();
      if (sessionId != _cameraSessionId) return;

      selectedCameraDetails.minAvailableZoom = await controller
          .getMinZoomLevel();
      if (sessionId != _cameraSessionId) return;

      selectedCameraDetails
        ..isZoomAble =
            selectedCameraDetails.maxAvailableZoom !=
            selectedCameraDetails.minAvailableZoom
        ..cameraLoaded = true
        ..cameraId = cameraId;

      qrCodePain = null;
      zoomButtonKey = GlobalKey();
      setState?.call();
    } catch (e) {
      if (e is CameraException) {
        Log.warn('Camera post-initialization failed (CameraException): $e');
      } else {
        Log.error('Error post-initializing camera: $e');
      }
      if (cameraController == controller) {
        cameraController = null;
        livePreview.value = false;
      }
      await disposeCameraController(controller);
      return;
    }
  }

  /// Starts the camera [suspendCamera] stopped. On failure it is closed, and
  /// [cameraController] is null for a new one to be created.
  Future<void> _resumeSuspendedCamera(CameraController controller) async {
    final started = Stopwatch()..start();
    try {
      await _setPlatformCameraSuspended(controller, suspended: false);
      // Only the Dart side still counts a preview paused for a photo as
      // paused: resuming the camera resumed its preview too.
      if (controller.value.isPreviewPaused) await controller.resumePreview();
      Log.breadcrumb(
        'camera_resumed',
        category: 'camera.lifecycle',
        data: {'elapsed_ms': started.elapsedMilliseconds},
      );
    } on Object catch (error, stackTrace) {
      Log.warn(
        'Could not resume the camera, opening it anew',
        error,
        stackTrace,
      );
      if (cameraController == controller) {
        cameraController = null;
        livePreview.value = false;
      }
      await disposeCameraController(controller);
      setState?.call();
    }
  }

  Future<void> onDoubleTap() async {
    if (!_canSwitchCameras) return;
    if (isDualCamera) {
      if (!_insetSwappedRecently) swapDualCameras();
      return;
    }
    await selectCamera((selectedCameraDetails.cameraId + 1) % 2, false);
  }

  bool get _insetSwappedRecently {
    final last = _lastInsetSwap;
    return last != null &&
        clock.now().difference(last) < const Duration(milliseconds: 400);
  }

  Future<void> onTapDown(TapDownDetails details) async {
    // A finger of a pinch is not a tap to focus.
    if (pinchZoomActive.value) return;
    if (isDualCamera) {
      // The dual camera has no tap to focus. A tap on the inset makes it the
      // large picture.
      final inset =
          dualInsetKey.currentContext?.findRenderObject() as RenderBox?;
      if (inset == null || !inset.hasSize || _insetSwappedRecently) return;
      final local = inset.globalToLocal(details.globalPosition);
      if (!(Offset.zero & inset.size).contains(local)) return;
      _lastInsetSwap = clock.now();
      swapDualCameras();
      await HapticFeedback.selectionClick();
      return;
    }
    final box =
        cameraPreviewKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final localPosition = box.globalToLocal(details.globalPosition);

    focusPointOffset = Offset(localPosition.dx, localPosition.dy);

    final dx = (localPosition.dx / box.size.width).clamp(0.0, 1.0);
    final dy = (localPosition.dy / box.size.height).clamp(0.0, 1.0);

    setState?.call();

    await HapticFeedback.lightImpact();
    try {
      await cameraController?.setFocusPoint(Offset(dx, dy));
      await cameraController?.setFocusMode(FocusMode.auto);
    } catch (e) {
      if (e is CameraException &&
          (e.code == 'setFocusPointFailed' || e.code == 'setFocusModeFailed')) {
        Log.info('Focus point or mode not supported on this device');
      } else {
        Log.warn(e);
      }
    }

    // display the focus point at least 500ms
    await Future.delayed(const Duration(milliseconds: 500));

    focusPointOffset = null;
    setState?.call();
  }

  final Map<DeviceOrientation, int> _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  void _processCameraImage(CameraImage image) {
    if (isVideoRecording || isSharePreviewIsShown || qrScanningPaused) {
      return;
    }
    if (cameraController?.description.lensDirection ==
            CameraLensDirection.front ||
        _isBusy) {
      return;
    }
    final now = clock.now();
    if (_lastBarcodeFrame != null &&
        now.difference(_lastBarcodeFrame!) <
            const Duration(milliseconds: 150)) {
      return;
    }
    _lastBarcodeFrame = now;
    final inputImage = _inputImageFromCameraImage(image);
    if (inputImage != null) unawaited(_processBarcode(inputImage));
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    final controller = cameraController;
    if (controller == null) return null;
    final camera = controller.description;
    final sensorOrientation = camera.sensorOrientation;

    InputImageRotation? rotation;

    if (Platform.isIOS) {
      rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    } else if (Platform.isAndroid) {
      var rotationCompensation =
          _orientations[controller.value.deviceOrientation];
      if (rotationCompensation == null) return null;
      if (camera.lensDirection == CameraLensDirection.front) {
        // front-facing
        rotationCompensation = (sensorOrientation + rotationCompensation) % 360;
      } else {
        // back-facing
        rotationCompensation =
            (sensorOrientation - rotationCompensation + 360) % 360;
      }
      rotation = InputImageRotationValue.fromRawValue(rotationCompensation);
    }
    if (rotation == null) return null;

    // get image format
    var format = InputImageFormatValue.fromRawValue(image.format.raw as int);
    // validate format depending on platform
    // only supported formats:
    // * nv21 for Android
    // * bgra8888 for iOS
    if (Platform.isAndroid && format == InputImageFormat.yuv420) {
      // https://developer.android.com/reference/kotlin/androidx/camera/core/ImageAnalysis#OUTPUT_IMAGE_FORMAT_NV21()
      format = InputImageFormat.nv21;
    }
    if (format == null ||
        (Platform.isAndroid && format != InputImageFormat.nv21) ||
        (Platform.isIOS && format != InputImageFormat.bgra8888)) {
      return null;
    }

    // since format is constraint to nv21 or bgra8888, both only have one plane
    if (image.planes.length != 1) return null;
    final plane = image.planes.first;

    // compose InputImage using bytes
    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation, // used only in Android
        format: format, // used only in iOS
        bytesPerRow: plane.bytesPerRow, // used only in iOS
      ),
    );
  }

  /// The scanned person's app usually accepts on its own within a moment. The
  /// snackbar is only for when it does not.
  Future<void> _finishContactRequest(PublicProfile profile) async {
    final connected = await KeyVerificationService.waitUntilConnected(
      profile.userId.toInt(),
    );
    if (connected != null) {
      contactsVerified[connected.userId] = ScannedVerifiedContact(
        contact: connected,
        verificationOk: true,
      );
      await _showVerifiedContact(connected);
      return;
    }
    final context = cameraPreviewKey.currentContext;
    if (context == null || !context.mounted) return;
    showSnackbar(
      context,
      context.lang.requestedUserToastText(profile.username),
      level: SnackbarLevel.success,
    );
  }

  /// [alreadyKnown] contacts were not connected by this scan, and may not
  /// have verified the user in return.
  Future<void> _showVerifiedContact(
    Contact contact, {
    bool alreadyKnown = false,
  }) async {
    // The popup replaces the acceptance notification, so it has to appear
    // even if the scanner was closed right after the scan.
    final cameraContext = cameraPreviewKey.currentContext;
    final cameraOpen = cameraContext != null && cameraContext.mounted;
    final context = cameraOpen
        ? cameraContext
        : rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    final action = await VerificationSuccessDialog.show(
      context,
      contact,
      message: alreadyKnown
          ? context.lang.verifiedPublicKey(getContactDisplayName(contact))
          : null,
      offerChat: true,
      offerScanAnother: cameraOpen,
    );
    switch (action) {
      case VerificationSuccessAction.openChat:
        await KeyVerificationService.openChat(contact);
      case VerificationSuccessAction.close:
        if (cameraOpen) onVerificationSuccessDismissed?.call(contact);
      case VerificationSuccessAction.scanAnother:
        break;
    }
  }

  Future<void> _processBarcode(InputImage inputImage) async {
    if (_isBusy) return;
    _isBusy = true;
    try {
      final barcodes = await _barcodeScanner.processImage(inputImage);
      final controller = cameraController;
      if (inputImage.metadata?.size != null &&
          inputImage.metadata?.rotation != null &&
          controller != null &&
          scanHighlightColor != null) {
        final painter = BarcodeDetectorPainter(
          barcodes,
          inputImage.metadata!.size,
          inputImage.metadata!.rotation,
          controller.description.lensDirection,
          scanHighlightColor!,
        );
        qrCodePain = CustomPaint(painter: painter);

        if (barcodes.isEmpty && timeSharedLinkWasSetWithQr != null) {
          if (timeSharedLinkWasSetWithQr!.isAfter(
            DateTime.now().subtract(const Duration(seconds: 2)),
          )) {
            setSharedLinkForPreview(null);
          }
        }

        for (final barcode in barcodes) {
          if (barcode.displayValue == null) continue;
          final link = barcode.displayValue!;

          if (link.startsWith(PasswordlessRecoveryService.linkPrefix)) {
            await PasswordlessRecoveryService.handleRecoveryLink(link);
            continue;
          }

          if (link.startsWith(QrCodeUtils.linkPrefix)) {
            if (_handledProfileLinks.contains(link)) continue;
            _handledProfileLinks.add(link);

            final result = await QrCodeUtils.handleQrCodeLink(link);
            final profile = result.profile;
            final contact = result.contact;

            if (result.status == QrCodeLinkStatus.contactRequested) {
              unawaited(HapticFeedback.heavyImpact());
              await _finishContactRequest(profile!);
              continue;
            }

            if (contact?.blocked ?? false) {
              await rust_contacts.updateContact(
                id: contact!.userId,
                patch: const ContactPatch(blocked: false),
                transaction: currentDatabaseSession(),
              );
            }

            if (result.status == QrCodeLinkStatus.newContact) {
              final context = cameraPreviewKey.currentContext;
              if (profile != null && context != null && context.mounted) {
                unawaited(HapticFeedback.heavyImpact());
                final shouldRequest = await AddContactSheet.show(
                  context,
                  profile.username,
                );
                if (shouldRequest == true && context.mounted) {
                  final success = await addNewContactFromPublicProfile(profile);
                  if (success) {
                    await _finishContactRequest(profile);
                  } else if (context.mounted) {
                    await showAlertDialog(
                      context,
                      context.lang.addFriendTitle,
                      context.lang.additionalUserAddError(profile.username),
                      customCancel: '',
                    );
                  }
                }
              }
              continue;
            }

            if (result.status != QrCodeLinkStatus.verified) {
              final context = cameraPreviewKey.currentContext;
              if (context != null && context.mounted) {
                unawaited(HapticFeedback.heavyImpact());
                await showQrCodeVerificationFailure(context, result);
              }
              continue;
            }

            if (contact != null && contactsVerified[contact.userId] == null) {
              contactsVerified[contact.userId] = ScannedVerifiedContact(
                contact: contact,
                verificationOk: true,
              );

              unawaited(HapticFeedback.heavyImpact());
              // Read again: a blocked contact was unblocked above.
              final current = await rust_contacts.getContact(
                id: contact.userId,
                transaction: currentDatabaseSession(),
              );
              await _showVerifiedContact(
                current ?? contact,
                alreadyKnown: true,
              );
            }
            continue;
          }

          // A memories importer code shown on a computer: scanned with the
          // camera, it may open the connect screen.
          if (MemoryImporterService.isPairingLink(link)) {
            if (_handledProfileLinks.contains(link)) continue;
            _handledProfileLinks.add(link);
            final context = cameraPreviewKey.currentContext;
            if (context != null && context.mounted) {
              unawaited(HapticFeedback.heavyImpact());
              await MemoryImporterService.openFromScanner(context, link);
            }
            continue;
          }

          if (link.startsWith('http://') || link.startsWith('https://')) {
            scannedUrl = link;
            if (sharedLinkForPreview == null) {
              timeSharedLinkWasSetWithQr = clock.now();
              setSharedLinkForPreview(
                Uri.parse(scannedUrl!),
                generatePreview: false,
              );
            }
          }
        }
      }
    } catch (e, stackTrace) {
      Log.error('QR-code processing failed: $e\n$stackTrace');
    } finally {
      _isBusy = false;
      setState?.call();
    }
  }
}

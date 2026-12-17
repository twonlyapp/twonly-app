import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_android_camerax/camera_android_camerax.dart';
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/protobuf/client/generated/qr.pb.dart';
import 'package:twonly/src/services/memories/memory_importer.service.dart';
import 'package:twonly/src/services/passwordless_recovery.service.dart'
    show PasswordlessRecoveryService;
import 'package:twonly/src/services/subscription.service.dart';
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

  /// Whether a camera is open, single or dual.
  bool get hasCamera => cameraController != null || dualCameraPreview != null;

  /// Whether the selfie fills the screen and the back camera is the inset.
  bool dualFrontIsMain = false;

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
    setState?.call();
  }

  Future<void> _startDualCamera(int sessionId) async {
    if (dualCameraPreview != null) return;
    final controllerToDispose = cameraController;
    if (controllerToDispose != null) {
      cameraController = null;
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
      selectedCameraDetails
        ..isZoomAble = false
        ..cameraLoaded = true;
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

  static Future<void> _runCameraOperation(Future<void> Function() operation) {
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
    contactsVerified = {};
    scannedNewProfiles = {};
    scannedUrl = null;
    isVideoRecording = false;
    final cameraControllerTemp = cameraController;
    cameraController = null;
    final dualCameraWasRunning = dualCameraPreview != null;
    dualCameraPreview = null;
    // The dual camera is for one photo, or until the camera page is left.
    dualCameraEnabled = false;
    dualFrontIsMain = false;
    dualFirstShot = null;
    dualFirstCameraId = null;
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

    selectedCameraDetails.isZoomAble = false;
    _lastBarcodeFrame = null;
    final currentController = cameraController;
    // Preserve an active recording's preset when switching lenses. Recreating
    // its controller just to lower the selfie preview would end the video.
    final resolution = isVideoRecording && currentController != null
        ? currentController.resolutionPreset
        : cameraPreviewResolution(
            AppEnvironment.cameras[cameraId].lensDirection,
          );
    final highResolutionStills =
        Platform.isAndroid && hqImagesEnabled(userService.currentUser);
    if (currentController == null ||
        !currentController.value.isInitialized ||
        currentController.resolutionPreset != resolution ||
        (!isVideoRecording &&
            highResolutionStills != _stillsAreHighResolution)) {
      final controllerToDispose = cameraController;
      cameraController = null;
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

      var controller = CameraController(
        AppEnvironment.cameras[cameraId],
        resolution,
        enableAudio: hasMic,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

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
        },
      );
      try {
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
            AppEnvironment.cameras[cameraId],
            resolution,
            enableAudio: hasMic,
          );
          await controller.initialize();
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

        if (controller.description.lensDirection != CameraLensDirection.front &&
            !_qrScanningPaused) {
          stage = 'start_image_stream';
          await controller.startImageStream(_processCameraImage);
        }
        if (sessionId != _cameraSessionId) {
          await disposeCameraController(controller);
          return;
        }

        stage = 'set_zoom';
        await controller.setZoomLevel(selectedCameraDetails.scaleFactor);
        if (sessionId != _cameraSessionId) {
          await disposeCameraController(controller);
          return;
        }

        // Stabilization buys its steadiness with a margin of sensor pixels to
        // warp against, so it always narrows the field of view. On Android
        // level2 maps to Camera2's PREVIEW_STABILIZATION, which narrows the
        // preview by the same amount as the recording, so the viewfinder
        // shows what gets sent; level1 is plain VIDEO_STABILIZATION_MODE_ON,
        // which crops the recording alone and leaves the preview wider than
        // the result. On iOS level2 is AVFoundation's `.cinematic`, which
        // crops harder than the `.standard` level1 maps to without matching
        // the preview any better, so iOS stays where it was. Both fall back
        // down the levels, and finally to off, on a camera without the mode.
        stage = 'set_stabilization';
        await controller.setVideoStabilizationMode(
          Platform.isAndroid
              ? VideoStabilizationMode.level2
              : VideoStabilizationMode.level1,
        );
        if (sessionId != _cameraSessionId) {
          await disposeCameraController(controller);
          return;
        }

        cameraController = controller;
        assignedToGlobal = true;
        Log.breadcrumb(
          'camera_setup_finished',
          category: 'camera.lifecycle',
          data: {
            'elapsed_ms': started.elapsedMilliseconds,
          },
        );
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
        if (!assignedToGlobal) {
          await disposeCameraController(controller);
        } else {
          if (cameraController == controller) {
            cameraController = null;
          }
          await disposeCameraController(controller);
        }
        setState?.call();
        return;
      }
    } else {
      try {
        if (!isVideoRecording && currentController.value.isStreamingImages) {
          try {
            await currentController.stopImageStream();
          } catch (e) {
            Log.warn('Could not stop image stream: $e');
          }
        }
        if (sessionId != _cameraSessionId) return;

        selectedCameraDetails.scaleFactor = 1;

        await currentController.setZoomLevel(1);
        if (sessionId != _cameraSessionId) return;

        await currentController.setDescription(
          AppEnvironment.cameras[cameraId],
        );
        if (sessionId != _cameraSessionId) return;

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
        return;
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
      }
      await disposeCameraController(controller);
      return;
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
              final context = cameraPreviewKey.currentContext;
              if (context != null && context.mounted) {
                unawaited(HapticFeedback.heavyImpact());
                showSnackbar(
                  context,
                  context.lang.requestedUserToastText(profile!.username),
                  level: SnackbarLevel.success,
                );
              }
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
                  if (context.mounted) {
                    if (success) {
                      showSnackbar(
                        context,
                        context.lang.requestedUserToastText(profile.username),
                        level: SnackbarLevel.success,
                      );
                    } else {
                      await showAlertDialog(
                        context,
                        context.lang.addFriendTitle,
                        context.lang.additionalUserAddError(profile.username),
                        customCancel: '',
                      );
                    }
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
              final context = cameraPreviewKey.currentContext;
              if (context != null && context.mounted) {
                await VerificationSuccessDialog.show(context, contact);
                onVerificationSuccessDismissed?.call(contact);
              }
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

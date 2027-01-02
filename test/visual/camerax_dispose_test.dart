// The bundled CameraX plugin is part of this app, so its cleanup is tested
// here against its own proxy types.
import 'package:camera_android_camerax/camera_android_camerax.dart';
import 'package:camera_android_camerax/src/camerax_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _calls = <String>[];

class _MissingSurfacePreview implements Preview {
  @override
  Future<void> releaseSurfaceProvider() async => throw PlatformException(
    code: 'IllegalStateException',
    message:
        'releaseFlutterSurfaceTexture() cannot be called if the flutterSurfaceProducer for the camera preview has not yet been initialized.',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Provider implements ProcessCameraProvider {
  @override
  Future<void> unbindAll() async => _calls.add('unbindAll');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Refuses to bind the photo output, as some devices do after a recording.
class _NoPhotoOutput extends _Provider {
  @override
  Future<bool> isBound(UseCase useCase) async => useCase is VideoCapture;

  @override
  Future<void> unbind(List<UseCase> useCases) async => _calls.add('unbind');

  @override
  Future<Camera> bindToLifecycle(
    CameraSelector cameraSelector,
    List<UseCase> useCases,
  ) async {
    _calls.add('bind');
    throw PlatformException(
      code: 'IllegalArgumentException',
      message: 'No supported surface combination is found for camera device',
    );
  }
}

class _Selector implements CameraSelector {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Video implements VideoCapture {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Photo implements ImageCapture {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Finalized implements VideoRecordEventFinalize {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Recording implements Recording {
  @override
  Future<void> close() async =>
      AndroidCameraCameraX.videoRecordingEventStreamController.add(
        _Finalized(),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Orientation implements DeviceOrientationManager {
  @override
  Future<void> stopListeningForDeviceOrientationChange() async =>
      _calls.add('stopOrientation');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Camera extends AndroidCameraCameraX {
  final _orientation = _Orientation();

  @override
  DeviceOrientationManager get deviceOrientationManager => _orientation;
}

void main() {
  setUp(_calls.clear);

  test('a missing preview surface still unbinds the camera', () async {
    final camera = _Camera()
      ..preview = _MissingSurfacePreview()
      ..processCameraProvider = _Provider();

    await expectLater(camera.dispose(0), throwsA(isA<PlatformException>()));
    expect(_calls, ['unbindAll', 'stopOrientation']);
  });

  test('a finished video survives a refused photo output', () async {
    final camera = _Camera()
      ..stillsAreHighResolutionForTesting = true
      ..processCameraProvider = _NoPhotoOutput()
      ..cameraSelector = _Selector()
      ..videoCapture = _Video()
      ..imageCapture = _Photo()
      ..recording = _Recording()
      ..videoOutputPath = '/tmp/REC1.mp4';

    final video = await camera.stopVideoRecording(0);

    expect(video.path, '/tmp/REC1.mp4');
    expect(camera.recording, isNull);
    expect(_calls, ['unbind', 'bind']);
  });
}

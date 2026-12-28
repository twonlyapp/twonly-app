import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/dual_camera.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';

DualCameraStream _stream(int id, double maxZoom) => DualCameraStream(
  textureId: id,
  width: 720,
  height: 1280,
  quarterTurns: 0,
  mirror: false,
  maxZoom: maxZoom,
);

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('eu.twonly/dual_camera');

  test('each dual camera keeps its own zoom', () async {
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setZoom') calls.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final mc = MainCameraController()
      ..dualCameraPreview = DualCameraPreview(
        back: _stream(1, 8),
        front: _stream(2, 4),
      );
    final details = mc.selectedCameraDetails..scaleFactor = 2;
    expect(mc.showsCamera, isTrue);
    await mc.setZoomLevel(2);

    mc.swapDualCameras();
    expect(details.scaleFactor, 1);
    expect(details.maxAvailableZoom, 4);
    expect(details.isZoomAble, isTrue);
    await mc.setZoomLevel(3);
    details.scaleFactor = 3;

    mc.swapDualCameras();
    expect(details.scaleFactor, 2);
    expect(details.maxAvailableZoom, 8);
    expect(calls, [
      {'front': false, 'level': 2.0},
      {'front': true, 'level': 3.0},
    ]);
  });
}

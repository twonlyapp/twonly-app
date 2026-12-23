import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/themes/dark.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';

const _description = CameraDescription(
  name: 'back',
  lensDirection: CameraLensDirection.back,
  sensorOrientation: 90,
);

class _FakeCamera extends CameraController {
  _FakeCamera() : super(_description, ResolutionPreset.high) {
    value = value.copyWith(
      isInitialized: true,
      previewSize: const Size(1280, 720),
      deviceOrientation: DeviceOrientation.portraitUp,
    );
  }

  @override
  Widget buildPreview() => const ColoredBox(color: Color(0xFFFF0000));
}

void main() {
  for (final (name, theme) in [('light', lightTheme), ('dark', darkTheme)]) {
    testWidgets('a stopped preview shows the $name surface', (tester) async {
      final controller = MainCameraController()
        ..cameraController = _FakeCamera();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Stack(
              children: [MainCameraPreview(mainCameraController: controller)],
            ),
          ),
        ),
      );

      final cover = find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox && widget.color == theme.colorScheme.surface,
      );
      double opacity() => tester
          .widget<FadeTransition>(
            find
                .ancestor(
                  of: find.descendant(
                    of: find.byType(MainCameraPreview),
                    matching: cover,
                  ),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;

      expect(theme.scaffoldBackgroundColor, theme.colorScheme.surface);
      expect(opacity(), 1);

      controller.livePreview.value = true;
      await tester.pumpAndSettle();
      expect(opacity(), 0);

      // The old frame must not be seen for even one frame.
      controller.livePreview.value = false;
      await tester.pump();
      await tester.pump();
      expect(opacity(), 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

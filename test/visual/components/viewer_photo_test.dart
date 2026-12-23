import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/viewer_photo.comp.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('twonly-viewer-photo-');
    file = File('${directory.path}/image.png')
      ..writeAsBytesSync(
        File('assets/images/default_avatar.png').readAsBytesSync(),
      );
  });
  tearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    directory.deleteSync(recursive: true);
  });

  /// The photo inside a viewer that moves on with a tap, as the media viewer
  /// does, with the image decoded before the first frame.
  Future<List<bool>> showPhoto(
    WidgetTester tester, {
    required VoidCallback onTap,
  }) async {
    final zoomChanges = <bool>[];
    await tester.runAsync(() => precacheViewerImage(file, source: 'test'));
    await tester.pumpWidget(
      MaterialApp(
        home: GestureDetector(
          onTap: onTap,
          child: ViewerPhotoComp(
            file: file,
            errorBuilder: (_) => const Text('broken'),
            onZoomChanged: zoomChanges.add,
          ),
        ),
      ),
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);
    return zoomChanges;
  }

  testWidgets('a tap reaches the viewer without waiting for a double tap', (
    tester,
  ) async {
    var taps = 0;
    await showPhoto(tester, onTap: () => taps++);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ViewerPhotoComp)),
    );
    await gesture.up();
    // No time passes: a double tap recognizer would still hold the tap back.
    expect(taps, 1);
  });

  testWidgets('two fingers zoom in, and the viewer is told about it', (
    tester,
  ) async {
    var taps = 0;
    final zoomChanges = await showPhoto(tester, onTap: () => taps++);
    final center = tester.getCenter(find.byType(ViewerPhotoComp));

    final first = await tester.startGesture(center - const Offset(20, 0));
    final second = await tester.startGesture(center + const Offset(20, 0));
    for (var step = 1; step <= 10; step++) {
      await first.moveTo(center - Offset(20.0 + step * 10, 0));
      await second.moveTo(center + Offset(20.0 + step * 10, 0));
      await tester.pump();
    }
    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(2),
    );
    expect(zoomChanges, [true]);
    expect(taps, 0);
  });
}

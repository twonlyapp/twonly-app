import 'dart:io';
import 'dart:ui' show GestureSettings;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/drag_to_dismiss.comp.dart';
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

  Matrix4 transformation(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value;

  testWidgets('a tap with two fingers neither zooms nor counts as a tap', (
    tester,
  ) async {
    var taps = 0;
    final zoomChanges = await showPhoto(tester, onTap: () => taps++);
    final center = tester.getCenter(find.byType(ViewerPhotoComp));

    final first = await tester.startGesture(center - const Offset(40, 0));
    final second = await tester.startGesture(center + const Offset(40, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    expect(transformation(tester), Matrix4.identity());
    expect(zoomChanges, [true, false]);
    expect(taps, 0);
  });

  testWidgets('one finger moves the zoomed image, up to its edge', (
    tester,
  ) async {
    await showPhoto(tester, onTap: () {});
    final center = tester.getCenter(find.byType(ViewerPhotoComp));
    final first = await tester.startGesture(center - const Offset(50, 0));
    final second = await tester.startGesture(center + const Offset(50, 0));
    await first.moveTo(center - const Offset(100, 0));
    await second.moveTo(center + const Offset(100, 0));
    await tester.pump();
    expect(transformation(tester).getMaxScaleOnAxis(), closeTo(2, 0.01));

    // The finger left over from the pinch.
    await second.up();
    final before = transformation(tester).getTranslation().x;
    await first.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(
      transformation(tester).getTranslation().x,
      closeTo(before + 30, 0.01),
    );
    await first.up();
    await tester.pumpAndSettle();

    // A new finger.
    await tester.timedDrag(
      find.byType(ViewerPhotoComp),
      const Offset(3000, 0),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(transformation(tester).getTranslation().x, closeTo(0, 0.01));
    expect(transformation(tester).getMaxScaleOnAxis(), closeTo(2, 0.01));
  });

  // The first finger often moves before the second one lands. The swipes of
  // the viewer around the photo must not keep it from zooming then.
  for (final memories in [false, true]) {
    for (final touchSlop in [8.0, 18.0]) {
      for (final drift in [0.0, 6.0, 10.0, 20.0, 40.0]) {
        for (final direction in const [Offset(0, 1), Offset(1, 0)]) {
          testWidgets('zooms in the ${memories ? 'memories' : 'media'} viewer '
              'with touch slop $touchSlop after the first finger moved '
              '${direction * drift}', (tester) async {
            tester.view.gestureSettings = GestureSettings(
              physicalTouchSlop: touchSlop * tester.view.devicePixelRatio,
            );
            addTearDown(tester.view.reset);
            await tester.runAsync(
              () => precacheViewerImage(file, source: 'test'),
            );
            var zoomed = false;
            var dismissals = 0;
            final vertical = PageController(initialPage: 1);
            final horizontal = PageController();
            addTearDown(vertical.dispose);
            addTearDown(horizontal.dispose);

            await tester.pumpWidget(
              MaterialApp(
                home: StatefulBuilder(
                  builder: (context, setState) {
                    final photo = ViewerPhotoComp(
                      file: file,
                      errorBuilder: (_) => const Text('broken'),
                      onTap: memories ? () {} : null,
                      onZoomChanged: (value) => setState(() => zoomed = value),
                    );
                    if (!memories) {
                      return DragToDismissComp(
                        backgroundColor: Colors.black,
                        enabled: !zoomed,
                        onDismissed: () => dismissals++,
                        child: photo,
                      );
                    }
                    final physics = zoomed
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          );
                    return PageView(
                      controller: vertical,
                      scrollDirection: Axis.vertical,
                      physics: physics,
                      children: [
                        const SizedBox.expand(),
                        PageView(
                          controller: horizontal,
                          physics: physics,
                          children: [photo, const SizedBox.expand()],
                        ),
                      ],
                    );
                  },
                ),
              ),
            );
            final photo = find.byType(ViewerPhotoComp);
            final origin = tester.getTopLeft(photo);
            final center = tester.getCenter(photo);

            // Downwards and to the left, the ways that close and turn pages.
            final way = direction.dy == 1 ? direction : -direction;
            var a = center + way * 40;
            var b = center - way * 40;
            final first = await tester.startGesture(a);
            for (var step = 0; step < 4; step++) {
              a += way * (drift / 4);
              await first.moveTo(a);
              await tester.pump(const Duration(milliseconds: 8));
            }
            final second = await tester.startGesture(b);
            for (var step = 0; step < 20; step++) {
              a += way * 5;
              b -= way * 5;
              await first.moveTo(a);
              await second.moveTo(b);
              await tester.pump(const Duration(milliseconds: 8));
            }
            await first.up();
            await second.up();
            await tester.pumpAndSettle();

            expect(
              transformation(tester).getMaxScaleOnAxis(),
              // Not exact: the photo still springs back during the pinch.
              closeTo((280 + drift) / (80 + drift), 0.1),
            );
            expect(zoomed, isTrue);
            expect(dismissals, 0);
            // The swipe that had started is undone.
            expect(tester.getTopLeft(photo), origin);
          });
        }
      }
    }
  }
}

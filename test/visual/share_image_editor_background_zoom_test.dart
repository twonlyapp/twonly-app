import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/image_item.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/background.layer.dart';

/// The background zoom sits on top of the filter carousel, so it is tested
/// with a plain [PageView] standing in for the carousel.
Future<(BackgroundLayerData, PageController)> _pumpEditor(
  WidgetTester tester,
) async {
  final background = BackgroundLayerData(
    key: GlobalKey(),
    image: ImageItem()
      ..width = 300
      ..height = 500,
  );
  final pages = PageController();
  addTearDown(pages.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 300,
          height: 500,
          child: BackgroundTransformGestures(
            layerData: background,
            child: PageView(
              controller: pages,
              children: const [SizedBox.expand(), SizedBox.expand()],
            ),
          ),
        ),
      ),
    ),
  );
  return (background, pages);
}

void main() {
  testWidgets('pinching with two fingers zooms the background', (
    tester,
  ) async {
    final (background, pages) = await _pumpEditor(tester);
    final center = tester.getCenter(find.byType(PageView));

    final left = await tester.startGesture(center - const Offset(40, 0));
    final right = await tester.startGesture(
      center + const Offset(40, 0),
      pointer: 2,
    );
    for (var i = 0; i < 5; i++) {
      await left.moveBy(const Offset(-15, 0));
      await right.moveBy(const Offset(15, 0));
      await tester.pump();
    }
    await left.up();
    await right.up();
    await tester.pumpAndSettle();

    expect(background.transform.value.scale, greaterThan(1.5));
    expect(background.isTransformed, isTrue);
    expect(pages.page, 0);
  });

  testWidgets('one finger still swipes the filters', (tester) async {
    final (background, pages) = await _pumpEditor(tester);

    await tester.fling(find.byType(PageView), const Offset(-200, 0), 1000);
    await tester.pumpAndSettle();

    expect(pages.page, 1);
    expect(background.isTransformed, isFalse);
  });

  testWidgets('the background cannot be zoomed out below its fitted size', (
    tester,
  ) async {
    final (background, _) = await _pumpEditor(tester);
    final center = tester.getCenter(find.byType(PageView));

    final left = await tester.startGesture(center - const Offset(100, 0));
    final right = await tester.startGesture(
      center + const Offset(100, 0),
      pointer: 2,
    );
    for (var i = 0; i < 5; i++) {
      await left.moveBy(const Offset(15, 0));
      await right.moveBy(const Offset(-15, 0));
      await tester.pump();
    }
    await left.up();
    await right.up();
    await tester.pumpAndSettle();

    expect(background.transform.value.scale, 1);
    expect(background.transform.value.offset, Offset.zero);
  });
}

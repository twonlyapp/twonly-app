import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/components/back_gesture_guard.comp.dart';

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<ScrollController> pumpList(
    WidgetTester tester,
    Axis axis, {
    VoidCallback? onTap,
    double inset = 30,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            systemGestureInsets: EdgeInsets.symmetric(horizontal: inset),
          ),
          child: BackGestureGuard(
            child: GestureDetector(
              onTap: onTap,
              child: ListView(
                controller: controller,
                scrollDirection: axis,
                children: const [SizedBox(width: 5000, height: 5000)],
              ),
            ),
          ),
        ),
      ),
    );
    controller.jumpTo(500);
    await tester.pump();
    return controller;
  }

  /// The furthest the list moved while the finger did.
  Future<double> swipe(
    WidgetTester tester,
    ScrollController controller,
    Offset from,
    Offset step,
  ) async {
    final gesture = await tester.startGesture(from);
    var moved = 0.0;
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(step);
      await tester.pump();
      final offset = (controller.offset - 500).abs();
      if (offset > moved) moved = offset;
    }
    await gesture.cancel();
    await tester.pumpAndSettle();
    return moved;
  }

  testWidgets('back swipes do not scroll', variant: android, (tester) async {
    for (final axis in Axis.values) {
      final controller = await pumpList(tester, axis);
      for (final step in [const Offset(5, 3), const Offset(40, 25)]) {
        expect(
          await swipe(tester, controller, const Offset(10, 300), step),
          0,
        );
        expect(
          await swipe(
            tester,
            controller,
            const Offset(790, 300),
            Offset(-step.dx, step.dy),
          ),
          0,
        );
      }
    }
  });

  testWidgets('other drags still scroll', variant: android, (tester) async {
    var controller = await pumpList(tester, Axis.horizontal);
    expect(
      await swipe(
        tester,
        controller,
        const Offset(400, 300),
        const Offset(10, 0),
      ),
      greaterThan(0),
    );
    controller = await pumpList(tester, Axis.vertical);
    expect(
      await swipe(
        tester,
        controller,
        const Offset(10, 300),
        const Offset(2, 10),
      ),
      greaterThan(0),
    );
    // Three button navigation.
    controller = await pumpList(tester, Axis.horizontal, inset: 0);
    expect(
      await swipe(
        tester,
        controller,
        const Offset(10, 300),
        const Offset(10, 0),
      ),
      greaterThan(0),
    );
  });

  testWidgets('taps at the edge still work', variant: android, (tester) async {
    var taps = 0;
    await pumpList(tester, Axis.vertical, onTap: () => taps++);
    await tester.tapAt(const Offset(10, 300));
    await tester.tapAt(const Offset(790, 300));
    expect(taps, 2);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/drag_to_dismiss.comp.dart';

void main() {
  late int dismissals;
  late int taps;

  setUp(() {
    dismissals = 0;
    taps = 0;
  });

  Future<void> show(WidgetTester tester, {bool enabled = true}) {
    return tester.pumpWidget(
      MaterialApp(
        home: DragToDismissComp(
          backgroundColor: Colors.black,
          enabled: enabled,
          onDismissed: () => dismissals++,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(key: Key('content')),
          ),
        ),
      ),
    );
  }

  Offset contentOffset(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(const Key('content')));

  testWidgets('pulling down far enough closes', (tester) async {
    await show(tester);
    await tester.timedDrag(
      find.byKey(const Key('content')),
      const Offset(0, DragToDismissComp.dismissDistance + 40),
      const Duration(seconds: 1),
    );
    expect(dismissals, 1);
  });

  testWidgets('a short pull follows the finger and springs back', (
    tester,
  ) async {
    await show(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('content'))),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(contentOffset(tester).dy, greaterThan(20));
    expect(
      tester.widget<ColoredBox>(find.byType(ColoredBox).first).color.a,
      lessThan(1),
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(dismissals, 0);
    expect(contentOffset(tester), Offset.zero);
  });

  testWidgets('a quick flick down closes', (tester) async {
    await show(tester);
    await tester.fling(
      find.byKey(const Key('content')),
      const Offset(0, 60),
      DragToDismissComp.dismissVelocity * 2,
    );
    expect(dismissals, 1);
  });

  testWidgets('taps still reach the content', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const Key('content')));
    expect(taps, 1);
    expect(dismissals, 0);
  });

  testWidgets('does nothing while disabled', (tester) async {
    await show(tester, enabled: false);
    await tester.timedDrag(
      find.byKey(const Key('content')),
      const Offset(0, 400),
      const Duration(seconds: 1),
    );
    expect(dismissals, 0);
    expect(contentOffset(tester), Offset.zero);
  });

  testWidgets('springs back when disabled in the middle of a drag', (
    tester,
  ) async {
    await show(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('content'))),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(contentOffset(tester).dy, greaterThan(20));

    await show(tester, enabled: false);
    await tester.pumpAndSettle();
    expect(contentOffset(tester), Offset.zero);
    await gesture.up();
    expect(dismissals, 0);
  });
}

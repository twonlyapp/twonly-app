import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart';

void main() {
  const safeArea = 34.0;

  Future<ScrollController> pump(
    WidgetTester tester, {
    required bool barShown,
    VoidCallback? onTap,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(800, 600),
            padding: EdgeInsets.only(bottom: safeArea),
          ),
          child: Scaffold(
            extendBody: true,
            body: ListView.builder(
              controller: controller,
              itemExtent: 50,
              itemCount: 100,
              itemBuilder: (_, i) => Text('$i'),
            ),
            bottomNavigationBar: HomeBarSwipeGuard(
              barShown: barShown,
              child: IgnorePointer(
                ignoring: !barShown,
                child: SizedBox(
                  height: 108,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: TextButton(
                      onPressed: onTap,
                      child: const Text('bar'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  Future<void> swipeUp(WidgetTester tester, double fromBottom) async {
    await tester.dragFrom(Offset(100, 600 - fromBottom), const Offset(0, -200));
    await tester.pumpAndSettle();
  }

  testWidgets('a swipe from below the bar does not scroll', (tester) async {
    final controller = await pump(tester, barShown: true);
    await swipeUp(tester, 5);
    await swipeUp(tester, safeArea + 5);
    expect(controller.offset, 0);

    await swipeUp(tester, 90);
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('a hidden bar guards the safe area only', (tester) async {
    final controller = await pump(tester, barShown: false);
    await swipeUp(tester, 5);
    expect(controller.offset, 0);

    await swipeUp(tester, safeArea + 5);
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('buttons above the guard still react', (tester) async {
    var taps = 0;
    await pump(tester, barShown: true, onTap: () => taps++);
    await tester.tap(find.text('bar'));
    expect(taps, 1);
  });
}

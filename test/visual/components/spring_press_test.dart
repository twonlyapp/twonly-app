import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/spring_press.comp.dart';

void main() {
  for (final move in [true, false]) {
    testWidgets(
      'remove SpringPress while pointer held, then ${move ? "move" : "lift"}',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Center(
              child: SpringPress(
                child: SizedBox.square(
                  dimension: 64,
                  child: ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
        );
        final finger = await tester.startGesture(
          tester.getCenter(find.byType(SpringPress)),
        );
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
        if (move) {
          await finger.moveBy(const Offset(2, 0));
        }
        await finger.up();
        expect(tester.takeException(), isNull);
      },
    );
  }
}

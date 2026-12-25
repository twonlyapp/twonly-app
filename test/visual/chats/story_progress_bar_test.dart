import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_progress_bar.comp.dart';

void main() {
  List<double> fills(WidgetTester tester) => tester
      .widgetList<FractionallySizedBox>(find.byType(FractionallySizedBox))
      .map((box) => box.widthFactor!)
      .toList();

  Future<void> pump(WidgetTester tester, Widget bar) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SizedBox(width: 300, child: bar)),
    ),
  );

  testWidgets('shown items and the current one are filled', (tester) async {
    await pump(tester, const StoryProgressBar(count: 4, current: 1));
    expect(fills(tester), [1, 1, 0, 0]);
  });

  testWidgets('a playing video fills its segment as it plays', (
    tester,
  ) async {
    final remaining = ValueNotifier<double>(1);
    addTearDown(remaining.dispose);
    await pump(
      tester,
      StoryProgressBar(count: 3, current: 2, remaining: remaining),
    );
    expect(fills(tester), [1, 1, 0]);
    remaining.value = 0.25;
    await tester.pump();
    expect(fills(tester), [1, 1, 0.75]);
  });
}

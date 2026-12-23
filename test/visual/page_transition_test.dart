import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/themes/dark.dart';
import 'package:twonly/src/visual/themes/light.dart';

void main() {
  for (final (name, theme) in [('light', lightTheme), ('dark', darkTheme)]) {
    testWidgets('$name theme shows the live page while it opens on Android', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: theme.copyWith(platform: TargetPlatform.android),
          home: const Text('home'),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('chat')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // A snapshot would hide everything that loads during the transition.
      final snapshots = tester.widgetList<SnapshotWidget>(
        find.byType(SnapshotWidget, skipOffstage: false),
      );
      expect(snapshots, isNotEmpty);
      expect(snapshots.any((s) => s.controller.allowSnapshotting), isFalse);

      await tester.pumpAndSettle();
      expect(find.text('chat'), findsOneWidget);
    });
  }
}

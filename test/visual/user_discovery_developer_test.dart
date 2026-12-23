import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/visual/views/settings/developer/user_discovery_developer.view.dart';

import '../helpers/native_database.dart';

void main() {
  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);
  testWidgets('scroll User Discovery Database down and back', (tester) async {
    AppEnvironment.initTesting();
    await tester.binding.setSurfaceSize(const Size(380, 172));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: UserDiscoveryDeveloperView()),
    );
    await pumpNative(tester);
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (final name in [
      'User Relations',
      'Other Promotions',
      'Own Promotions',
      'Shares',
    ]) {
      final tile = find.textContaining(name).first;
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.textContaining('Announced Users'), findsNothing);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.textContaining('Announced Users'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester);
  });
}

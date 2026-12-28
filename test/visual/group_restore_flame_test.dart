import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/groups.dart' as rust_groups;
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/groups/group.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(
      UserService()
        ..currentUser = testUserConfig(
          userId: 100,
          username: 'me',
          displayName: 'Me',
          subscriptionPlan: 'Plus',
          currentSetupPage: null,
          appVersion: 207,
        ),
    );
    final database = await TestDatabase.create();
    final lapsed =
        DateTime.now()
            .subtract(const Duration(days: 4))
            .millisecondsSinceEpoch ~/
        1000;
    for (final statement in [
      "INSERT INTO contacts(user_id, username, accepted) VALUES (1, 'alice', 1), (2, 'bob', 1)",
      for (final (id, left) in [('g', 0), ('left', 1)])
        '''
        INSERT INTO groups(group_id, group_name, is_direct_chat, left_group,
                           max_flame_counter, max_flame_counter_from,
                           last_message_send, last_message_received,
                           last_flame_counter_change)
        VALUES ('$id', 'Hiking', 0, $left, 12, $lapsed, $lapsed, $lapsed, $lapsed)''',
      "INSERT INTO group_members(group_id, contact_id) VALUES ('g', 1), ('g', 2), ('left', 1)",
    ]) {
      await database.customStatement(statement);
    }
  });

  tearDown(locator.reset);

  final offer = find.text('Restore your 12 lost flames');

  Future<void> open(WidgetTester tester, String groupId) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GroupView(groupId),
      ),
    );
    await pumpNative(
      tester,
      until: () => find.byType(ListView).evaluate().isNotEmpty,
    );
  }

  testWidgets('a group offers to restore its lost flames', (tester) async {
    await open(tester, 'g');
    await pumpNative(tester, until: () => offer.evaluate().isNotEmpty);
    await tester.tap(offer);
    await pumpNative(tester, until: () => offer.evaluate().isEmpty);

    final state = await runNative(
      tester,
      () => rust_groups.flameState(groupId: 'g'),
    );
    expect(state.counter, 12);
  });

  testWidgets('a group the user left offers no restore', (tester) async {
    await open(tester, 'left');
    // Rust would still allow it, so its answer has to be hidden by the view.
    expect(
      await runNative(
        tester,
        () => rust_groups.canRestoreFlames(groupId: 'left'),
      ),
      isTrue,
    );
    for (var i = 0; i < 20; i++) {
      await pumpNative(tester, until: () => true);
    }
    expect(offer, findsNothing);
  });
}

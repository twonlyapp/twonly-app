import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
    for (final (id, admin, left, unknown) in [
      ('admin', 1, 0, 1),
      ('member', 0, 0, 1),
      ('clean', 1, 0, 0),
      ('left', 0, 1, 1),
    ]) {
      await database.customStatement('''
        INSERT INTO groups(group_id, group_name, is_direct_chat,
                           is_group_admin, left_group, unknown_admin_keys)
        VALUES ('$id', 'Hiking', 0, $admin, $left, $unknown)''');
    }
  });

  tearDown(locator.reset);

  final warning = find.text('Unknown admin access');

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

  testWidgets('an admin is offered to remove the access', (tester) async {
    await open(tester, 'admin');
    await pumpNative(tester, until: () => warning.evaluate().isNotEmpty);
    await tester.tap(warning);
    await tester.pumpAndSettle();
    expect(find.text('Remove access'), findsOneWidget);
  });

  testWidgets('a member sees the warning without the offer', (tester) async {
    await open(tester, 'member');
    await pumpNative(tester, until: () => warning.evaluate().isNotEmpty);
    await tester.tap(warning);
    await tester.pumpAndSettle();
    expect(find.textContaining('An admin can remove'), findsOneWidget);
    expect(find.text('Remove access'), findsNothing);
  });

  for (final group in ['clean', 'left']) {
    testWidgets('no warning in the group "$group"', (tester) async {
      await open(tester, group);
      for (var i = 0; i < 20; i++) {
        await pumpNative(tester, until: () => true);
      }
      expect(warning, findsNothing);
    });
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/contact/contact.view.dart';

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
          subscriptionPlan: 'Free',
          currentSetupPage: null,
          appVersion: 207,
        ),
    );
    final database = await TestDatabase.create();
    for (final statement in [
      "INSERT INTO contacts(user_id, username, accepted) VALUES (1, 'alice', 1), (2, 'bob', 1)",
      "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('d1', 'alice', 1), ('d2', 'bob', 1), ('g', 'Hiking', 0)",
      "INSERT INTO group_members(group_id, contact_id) VALUES ('d1', 1), ('d2', 2), ('g', 2)",
    ]) {
      await database.customStatement(statement);
    }
  });

  tearDown(locator.reset);

  Future<Contact?> contact(WidgetTester tester, int id) => runNative(
    tester,
    () => rust_contacts.getContact(
      id: id,
      transaction: currentDatabaseSession(),
    ),
  );

  Future<Group?> group(WidgetTester tester, String id) => runNative(
    tester,
    () => rust_groups.getGroup(id: id, transaction: currentDatabaseSession()),
  );

  Future<void> openRemoveDialog(WidgetTester tester, int id) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => ContactView(id)),
            ),
            child: const Text('Home'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pump();
    await pumpNative(
      tester,
      until: () => find.byType(ListView).evaluate().isNotEmpty,
    );
    final remove = find.text('Remove contact');
    await tester.scrollUntilVisible(
      remove,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(remove);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(remove);
    await pumpNative(
      tester,
      until: () => find.byType(Dialog).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(MyButton, 'Remove contact'));
    await pumpNative(
      tester,
      until: () => find.byType(ContactView).evaluate().isEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Home'), findsOneWidget);
  }

  testWidgets('removes a contact who only has a direct chat', (tester) async {
    await openRemoveDialog(tester, 1);
    expect(find.textContaining('Hiking'), findsNothing);
    await confirm(tester);

    expect(await contact(tester, 1), isNull);
    expect(await group(tester, 'd1'), isNull);
    expect(await group(tester, 'd2'), isNotNull);
  });

  testWidgets('names the shared groups and hides the contact', (tester) async {
    await openRemoveDialog(tester, 2);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.textContaining('Hiking'),
      ),
      findsOneWidget,
    );
    await confirm(tester);

    final hidden = await contact(tester, 2);
    expect(hidden?.accepted, isFalse);
    expect(hidden?.deletedByUser, isTrue);
    expect(await group(tester, 'd2'), isNull);
    expect(await group(tester, 'g'), isNotNull);
  });
}

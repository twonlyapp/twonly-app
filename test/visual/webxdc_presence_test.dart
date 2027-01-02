import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/views/webxdc/webxdc_presence.comp.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

void main() {
  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await locator.reset();
    await TestDatabase.create();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 1,
      username: 'me',
      displayName: 'Me',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 180,
    );
  });
  tearDown(locator.reset);

  Future<void> createChat({required bool direct, required int members}) async {
    await testDatabase.customStatement(
      'INSERT INTO groups(group_id, group_name, is_direct_chat) '
      "VALUES ('chat', 'Chat', ?)",
      [if (direct) 1 else 0],
    );
    for (var id = 2; id < 2 + members; id++) {
      await testDatabase.customStatement(
        'INSERT INTO contacts(user_id, username) VALUES (?, ?)',
        [id, 'user$id'],
      );
      await testDatabase.customStatement(
        "INSERT INTO group_members(group_id, contact_id) VALUES ('chat', ?)",
        [id],
      );
    }
  }

  Future<void> announce(
    int id,
    String? instanceId, {
    Duration ago = Duration.zero,
  }) => testDatabase.customStatement(
    'UPDATE group_members SET open_webxdc_instance = ?, last_chat_opened = ? '
    'WHERE contact_id = ?',
    [instanceId, clock.now().subtract(ago).millisecondsSinceEpoch ~/ 1000, id],
  );

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Game'),
          actions: const [WebxdcPresence(groupId: 'chat', instanceId: 'game')],
        ),
      ),
    ),
  );

  final avatars = find.byType(AvatarIcon);
  final dots = find.byType(WebxdcPresenceDot);
  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: avatars, matching: find.byType(AnimatedOpacity)),
      )
      .opacity;
  int count(Finder finder) => finder.evaluate().length;

  testWidgets(
    'a direct chat shows the other person, live while they are here',
    (
      tester,
    ) async {
      await runNative(tester, () => createChat(direct: true, members: 1));
      await open(tester);
      await pumpNative(tester, until: () => count(avatars) == 1);
      expect(dots, findsNothing);
      expect(opacity(tester), lessThan(1));

      await runNative(tester, () => announce(2, 'game'));
      await pumpNative(tester, until: () => count(dots) == 1);
      expect(opacity(tester), 1);
      expect(find.bySemanticsLabel('user2 is here too'), findsOneWidget);

      // The dot comes to rest instead of keeping Flutter drawing.
      await tester.pumpAndSettle();

      await runNative(tester, () => announce(2, 'another-game'));
      await pumpNative(tester, until: () => count(dots) == 0);
      expect(avatars, findsOneWidget);

      // Back in the chat itself: here no longer, though the chat is open.
      await runNative(tester, () => announce(2, 'game'));
      await pumpNative(tester, until: () => count(dots) == 1);
      await runNative(tester, () => announce(2, null));
      await pumpNative(tester, until: () => count(dots) == 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpNative(tester);
    },
  );

  testWidgets('an announcement that was not repeated runs out', (tester) async {
    await runNative(tester, () async {
      await createChat(direct: true, members: 1);
      await announce(2, 'game', ago: const Duration(seconds: 12));
    });
    await open(tester);
    await pumpNative(tester, until: () => count(dots) == 1);

    // Nothing is written from here on, only time passes.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(dots, findsNothing);
    expect(avatars, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester);
  });

  testWidgets('a group shows only who is here, three at most', (tester) async {
    await runNative(tester, () => createChat(direct: false, members: 6));
    await open(tester);
    await pumpNative(tester);
    expect(avatars, findsNothing);

    await runNative(tester, () => announce(3, 'game'));
    await pumpNative(tester, until: () => count(avatars) == 1);

    await runNative(tester, () async {
      for (final id in [2, 4, 5, 6]) {
        await announce(id, 'game');
      }
    });
    await pumpNative(tester, until: () => count(find.text('+2')) == 1);
    expect(avatars, findsNWidgets(3));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/user_config.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/settings/chat/chat_reactions.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

Finder _animated(String emoji) => find.byWidgetPredicate(
  (widget) => widget is EmojiAnimationComp && widget.emoji == emoji,
);

void main() {
  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    await UserService.save(
      testUserConfig(
        userId: 1,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: 'Free',
        currentSetupPage: null,
        appVersion: 192,
      ),
    );
  });
  tearDown(locator.reset);

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ChatReactionSelectionView(),
      ),
    );
    await tester.pump();
  }

  Future<List<String>?> saved(WidgetTester tester) async =>
      (await runNative(tester, UserConfigApi.load))?.preSelectedEmojies;

  testWidgets('picked reactions move, the others are text', (tester) async {
    await open(tester);
    final defaults = EmojiAnimationComp.animatedIconKeys.sublist(0, 6);
    for (final emoji in defaults) {
      expect(_animated(emoji), findsOneWidget, reason: emoji);
    }
    final other = EmojiAnimationComp.animatedIconKeys[6];
    expect(_animated(other), findsNothing);
    expect(find.text(other), findsOneWidget);
  });

  testWidgets('removing a reaction is saved on its own', (tester) async {
    await open(tester);
    final defaults = EmojiAnimationComp.animatedIconKeys.sublist(0, 6);

    await tester.tap(_animated(defaults.first));
    await pumpNative(
      tester,
      until: () => userService.currentUser.preSelectedEmojies != null,
    );
    expect(await saved(tester), defaults.sublist(1));
    expect(_animated(defaults.first), findsNothing);

    final added = EmojiAnimationComp.animatedIconKeys[6];
    await tester.tap(find.text(added));
    await pumpNative(
      tester,
      until: () =>
          userService.currentUser.preSelectedEmojies?.contains(added) ?? false,
    );
    expect(await saved(tester), [...defaults.sublist(1), added]);
  });

  testWidgets('no more than twelve', (tester) async {
    final twelve = EmojiAnimationComp.animatedIconKeys.sublist(0, 12);
    await runNative(
      tester,
      () => UserService.update((user) => user.preSelectedEmojies = twelve),
    );
    await open(tester);

    await tester.tap(find.text(EmojiAnimationComp.animatedIconKeys[12]));
    await tester.pump();
    expect(
      find.text(
        lookupAppLocalizations(
          const Locale('en'),
        ).settingsPreSelectedReactionsError,
      ),
      findsOneWidget,
    );
    expect(await saved(tester), twelve);
  });
}

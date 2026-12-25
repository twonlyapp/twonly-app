import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/bridge/user_config.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/core/user_config.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/settings/chat/streak_icon.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

Finder _emoji(String emoji) => find.byWidgetPredicate(
  (widget) => widget is EmojiAnimationComp && widget.emoji == emoji,
);

EmojiAnimationComp _icon(WidgetTester tester, String emoji) =>
    tester.widget<EmojiAnimationComp>(_emoji(emoji).first);

Widget _app(Widget home) => MaterialApp(
  theme: lightTheme,
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: home),
);

Widget _router(Widget home) => MaterialApp.router(
  theme: lightTheme,
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  routerConfig: GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(
        path: Routes.settingsSubscription,
        builder: (_, _) => const Scaffold(body: Text('subscription page')),
      ),
    ],
  ),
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
        subscriptionPlan: 'Pro',
        currentSetupPage: null,
        appVersion: 192,
      ),
    );
  });
  tearDown(locator.reset);

  Future<void> update(
    WidgetTester tester,
    void Function(UserConfig user) change,
  ) async {
    await runNative(tester, () => UserService.update(change));
    await tester.pump();
  }

  testWidgets('counters on screen follow the picked icon and animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const FlameCounterWidget(
          state: FlameState(counter: 5, isExpiring: false, isBestFriend: false),
        ),
      ),
    );
    expect(_icon(tester, '🔥').stillAt, isNull);

    await update(tester, (user) => user.streakEmoji = '😂');
    expect(_emoji('🔥'), findsNothing);
    expect(_icon(tester, '😂').stillAt, isNull);

    await update(tester, (user) => user.animateStreakIcon = false);
    // Still means text: some animations start with an empty frame.
    expect(_emoji('😂'), findsNothing);
    expect(find.text('😂'), findsOneWidget);

    // An emoji without an animation still shows, as text.
    await update(tester, (user) => user.streakEmoji = '🌵');
    expect(find.text('🌵'), findsOneWidget);
  });

  testWidgets('best friends keep their own icon', (tester) async {
    await update(tester, (user) => user.streakEmoji = '😂');
    await tester.pumpWidget(
      _app(
        const FlameCounterWidget(
          state: FlameState(counter: 5, isExpiring: false, isBestFriend: true),
        ),
      ),
    );
    expect(_emoji('❤️‍🔥'), findsOneWidget);
    expect(_emoji('😂'), findsNothing);
  });

  testWidgets('the picker saves the choice and the default stays unset', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const StreakIconView()));
    await tester.pump();

    // The grid offers it, still, until it is picked.
    expect(_emoji('😂'), findsNothing);
    expect(find.text('😂'), findsOneWidget);
    await tester.tap(find.text('😂'));
    await pumpNative(
      tester,
      until: () => userService.currentUser.streakEmoji == '😂',
    );
    final saved = await runNative(tester, UserConfigApi.load);
    expect(saved?.streakEmoji, '😂');
    // Picked: it moves in the grid and in the preview.
    expect(_emoji('😂'), findsNWidgets(2));
    expect(
      tester
          .widgetList<EmojiAnimationComp>(_emoji('😂'))
          .every((icon) => icon.stillAt == null),
      isTrue,
    );

    await tester.tap(find.text('🔥'));
    await pumpNative(
      tester,
      until: () => userService.currentUser.streakEmoji == null,
    );
    expect((await runNative(tester, UserConfigApi.load))?.streakEmoji, isNull);
  });

  testWidgets('without a paid plan the flame stays and picking offers plans', (
    tester,
  ) async {
    await update(
      tester,
      (user) => user
        ..subscriptionPlan = 'Free'
        // Picked under a former plan.
        ..streakEmoji = '😂'
        ..animateStreakIcon = false,
    );
    await tester.pumpWidget(
      _app(
        const FlameCounterWidget(
          state: FlameState(counter: 5, isExpiring: false, isBestFriend: false),
        ),
      ),
    );
    expect(_emoji('😂'), findsNothing);
    // Turning the animation off is free.
    expect(_emoji('🔥'), findsNothing);
    expect(find.text('🔥'), findsOneWidget);

    await tester.pumpWidget(_router(const StreakIconView()));
    await tester.pump();
    await tester.tap(find.text('😆'));
    await tester.pumpAndSettle();
    expect(find.text('subscription page'), findsOneWidget);
    expect(userService.currentUser.streakEmoji, '😂');

    // Back to the default is always allowed, to drop the old pick.
    await tester.pumpWidget(_router(const StreakIconView()));
    await tester.pump();
    // The preview shows the flame too; the grid comes after it.
    await tester.tap(find.text('🔥').last);
    await pumpNative(
      tester,
      until: () => userService.currentUser.streakEmoji == null,
    );
    expect(find.text('subscription page'), findsNothing);
  });
}

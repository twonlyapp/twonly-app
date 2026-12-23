import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/views/settings/help/help.view.dart';

import '../mocks/user_config.dart';

void main() {
  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('eu.twonly/app_info'),
          (_) async => {
            'version': '0.6.3',
            'packageName': 'eu.twonly',
            'osVersion': 'Android 15',
            'deviceModel': 'Pixel',
          },
        );
  });
  tearDown(locator.reset);

  for (final plan in SubscriptionPlan.values) {
    testWidgets('error tracking control for ${plan.name}', (tester) async {
      userService.currentUser = testUserConfig(
        userId: 1,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: plan.name,
        currentSetupPage: null,
        appVersion: 192,
      )..allowErrorTrackingViaSentry = true;

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HelpView(),
        ),
      );
      await tester.pumpAndSettle();

      final control = tester.widget<Switch>(find.byType(Switch));
      final row = tester.widget<ListTile>(
        find.ancestor(of: find.byType(Switch), matching: find.byType(ListTile)),
      );
      expect(control.value, isTrue);
      if (plan == SubscriptionPlan.Tester) {
        expect(control.onChanged, isNull);
        expect(row.onTap, isNull);
        await tester.tap(find.byType(Switch));
        await tester.pump();
        expect(userService.currentUser.allowErrorTrackingViaSentry, isTrue);
      } else {
        expect(control.onChanged, isNotNull);
        expect(row.onTap, isNotNull);
      }
    });
  }
}

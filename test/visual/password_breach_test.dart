import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/password_breach.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/onboarding/setup/backup.setup.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_setup.comp.dart';

import '../mocks/user_config.dart';

// SHA-1 of "password": 5BAA6 1E4C9B93F3F0682250B6CF8331B7EE68FD8
const _suffix = '1E4C9B93F3F0682250B6CF8331B7EE68FD8';
const _other = '0018A45C4D1DEF81644B54AB7F969B88D65';

void main() {
  Future<PasswordBreachResult> check(MockClientHandler handler) =>
      http.runWithClient(
        () => checkPasswordBreach('password'),
        () => MockClient(handler),
      );

  test('only the hash prefix is sent and a match is found', () async {
    late http.Request request;
    final result = await check((r) async {
      request = r;
      return http.Response('$_other:3\r\n$_suffix:42', 200);
    });
    expect(result, PasswordBreachResult.breached);
    expect(
      request.url.toString(),
      'https://api.pwnedpasswords.com/range/5BAA6',
    );
    expect(request.headers['Add-Padding'], 'true');
    expect(request.body, isEmpty);
  });

  test('other hashes and padding entries are no match', () async {
    expect(
      await check((_) async => http.Response('$_other:3\r\n$_suffix:0', 200)),
      PasswordBreachResult.notFound,
    );
  });

  test('a failed lookup is never reported as a safe password', () async {
    for (final handler in <MockClientHandler>[
      (_) async => http.Response('', 503),
      (_) async => http.Response('<html>Login</html>', 200),
      (_) async => throw const SocketException('offline'),
    ]) {
      expect(await check(handler), PasswordBreachResult.unavailable);
    }
  });

  Widget app(Widget home) => MaterialApp(
    theme: lightTheme,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  /// Submits "password" and returns the pending decision.
  Future<({Future<bool> decision})> confirm(
    WidgetTester tester,
    MockClientHandler handler, {
    bool checkBreaches = true,
  }) async {
    await tester.pumpWidget(app(const Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    final result = http.runWithClient(
      () => confirmBackupPassword(
        context,
        'password',
        checkBreaches: checkBreaches,
      ),
      () => MockClient(handler),
    );
    // The list of bad passwords is a real asset.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    return (decision: result);
  }

  void expectUnsafeStyle(WidgetTester tester, {required bool unsafe}) {
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is MyIcon &&
            w.icon == MyIcons.warningAmberRounded &&
            w.color == lightTheme.colorScheme.error,
      ),
      unsafe ? findsOneWidget : findsNothing,
    );
    expect(
      tester
          .widget<MyButton>(find.widgetWithText(MyButton, 'Continue anyway'))
          .variant,
      unsafe ? MyButtonVariant.errorMiddle : MyButtonVariant.secondaryMiddle,
    );
  }

  testWidgets('a breached password can be rejected or kept', (tester) async {
    Future<http.Response> breached(http.Request _) async =>
        http.Response('$_suffix:42', 200);

    var result = await confirm(tester, breached);
    expect(find.text('Password found in a data breach'), findsOneWidget);
    expectUnsafeStyle(tester, unsafe: true);
    await tester.tap(find.widgetWithText(MyButton, 'Try again'));
    await tester.pumpAndSettle();
    expect(await result.decision, isFalse);

    result = await confirm(tester, breached);
    await tester.tap(find.widgetWithText(MyButton, 'Continue anyway'));
    await tester.pumpAndSettle();
    expect(await result.decision, isTrue);
  });

  testWidgets('dismissing the warning rejects the password', (tester) async {
    final result = await confirm(
      tester,
      (_) async => http.Response('$_suffix:42', 200),
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(await result.decision, isFalse);
  });

  testWidgets('a failed check is shown', (tester) async {
    final result = await confirm(
      tester,
      (_) async => throw const SocketException('offline'),
    );
    expect(find.text('Data breach check failed'), findsOneWidget);
    expectUnsafeStyle(tester, unsafe: false);
    await tester.tap(find.widgetWithText(MyButton, 'Try again'));
    await tester.pumpAndSettle();
    expect(await result.decision, isFalse);
  });

  testWidgets('nothing is sent when the check is off', (tester) async {
    var requests = 0;
    final result = await confirm(tester, (_) async {
      requests++;
      return http.Response('', 200);
    }, checkBreaches: false);
    expect(requests, 0);
    expect(find.text('Insecure password'), findsOneWidget);
    expectUnsafeStyle(tester, unsafe: true);
    await tester.tap(find.widgetWithText(MyButton, 'Try again'));
    await tester.pumpAndSettle();
    expect(await result.decision, isFalse);
  });

  testWidgets('the info button explains without toggling', (tester) async {
    bool? changed;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: PasswordBreachCheckbox(
            value: true,
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('About the data breach check'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Have I Been Pwned'), findsOneWidget);
    expect(changed, isNull);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for known data breaches'));
    expect(changed, isFalse);
  });

  testWidgets('the setup checks for breaches unless unchecked', (tester) async {
    await locator.reset();
    locator.registerSingleton<UserService>(
      UserService()
        ..currentUser = testUserConfig(
          userId: 1,
          username: 'me',
          displayName: 'Me',
          subscriptionPlan: 'Free',
          currentSetupPage: 'backup',
          appVersion: 1,
        ),
    );
    addTearDown(locator.reset);
    await tester.pumpWidget(app(const Scaffold(body: BackupSetupPage())));
    await tester.pumpAndSettle();

    bool? checked() => tester
        .widget<PasswordBreachCheckbox>(find.byType(PasswordBreachCheckbox))
        .value;
    expect(checked(), isTrue);
    await tester.tap(find.text('Check for known data breaches'));
    await tester.pump();
    expect(checked(), isFalse);
  });
}

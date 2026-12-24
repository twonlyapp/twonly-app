import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/app_icon.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/elements/twonly_logo.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/settings/appearance.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('eu.twonly/app_icon');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  late String icon;
  late bool fails;

  setUpAll(() => initializeNativeDatabase(api: NativeTestApi()));
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await locator.reset();
    directory = await Directory.systemTemp.createTemp('twonly-app-icon-');
    AppEnvironment.initTesting(customSupportDir: directory.path);
    locator.registerSingleton<UserService>(UserService());
    await UserService.save(
      testUserConfig(
        userId: 1,
        username: 'icon',
        displayName: 'Icon',
        subscriptionPlan: 'Free',
        currentSetupPage: null,
        appVersion: 1,
      ),
    );
    icon = 'green';
    fails = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'get') return icon;
      if (fails) throw PlatformException(code: 'app_icon_failed');
      icon = (call.arguments as Map)['icon'] as String;
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await locator.reset();
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    String locale = 'en',
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = SettingsChangeProvider()..loadSettings();
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: lightTheme,
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const AppearanceView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Color shownInList(WidgetTester tester) =>
      tester.widget<TwonlyLogo>(find.byType(TwonlyLogo)).color;

  testWidgets('changes the app icon', (tester) async {
    await open(tester);
    expect(shownInList(tester), AppIconColor.green.links);

    await tester.tap(find.text('App icon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(AppIconColor.mint)));
    await tester.pumpAndSettle();

    expect(icon, 'mint');
    expect(shownInList(tester), AppIconColor.mint.links);
  });

  testWidgets('keeps showing the old icon when changing it fails', (
    tester,
  ) async {
    icon = 'dark';
    fails = true;
    await open(tester);
    await tester.tap(find.text('App icon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(AppIconColor.mint)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(icon, 'dark');
    expect(shownInList(tester), AppIconColor.dark.links);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('fits narrow screens with large text', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await open(tester, locale: locale.languageCode, textScale: 1.5);
      final title = lookupAppLocalizations(locale).settingsAppIcon;
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      await tester.pumpWidget(const SizedBox());
    }
  });
}

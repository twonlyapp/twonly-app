import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/qr.utils.dart';
import 'package:twonly/src/visual/components/share_profile_posters.comp.dart';
import 'package:twonly/src/visual/components/share_profile_sheet.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/themes/light.dart';

import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

class _Api extends NativeTestApi {
  @override
  Future<Uint8List>
  crateBridgeWrapperSignalRustSignalGetUserPublicKey() async => Uint8List(33);

  @override
  Future<String?> crateBridgeApiRustApiCurrentUserAvatarPath() async => null;
}

void main() {
  setUpAll(() => initializeNativeDatabase(api: _Api()));
  tearDownAll(RustLib.dispose);
  tearDown(locator.reset);

  Future<void> openSheet(
    WidgetTester tester, {
    required int score,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 42,
      username: 'maxmustermnn',
      displayName: 'Max Mustermann',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 192,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showShareProfileSheet(context, twonlyScore: score),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  test('a profile link has a key only when asked for', () {
    expect(QrCodeUtils.usernameLink('me'), 'https://me.twonly.eu/me');
    expect(
      QrCodeUtils.usernameLink('me', publicKey: [1, 2, 3]),
      'https://me.twonly.eu/me#AQID',
    );
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('all options fit in $locale', (tester) async {
      await openSheet(tester, score: 1234, locale: locale);
      expect(tester.takeException(), isNull);
      expect(find.byType(QrImageView), findsNWidgets(3));
    });
  }

  testWidgets('the contact picture survives a circular crop', (tester) async {
    await openSheet(tester, score: 1);
    final poster = find.byType(ContactMePoster);
    final circle = tester.getRect(poster);
    final code = tester.getRect(
      find.descendant(of: poster, matching: find.byType(QrImageView)),
    );
    final texts = find.descendant(of: poster, matching: find.byType(Text));
    for (final rect in [
      code,
      for (final text in texts.evaluate())
        tester.getRect(find.byWidget(text.widget)),
    ]) {
      for (final corner in [
        rect.topLeft,
        rect.topRight,
        rect.bottomLeft,
        rect.bottomRight,
      ]) {
        expect(
          (corner - circle.center).distance,
          lessThan(circle.width / 2),
        );
      }
    }
  });

  testWidgets('a score of zero is not offered', (tester) async {
    await openSheet(tester, score: 0);
    expect(find.byType(ScorePoster), findsNothing);
    expect(find.byType(QrCodePoster), findsOneWidget);
  });

  testWidgets('copying the link includes the key', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await openSheet(tester, score: 0);
    await tester.tap(
      find.widgetWithText(MyButton, 'Copy'),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(copied, startsWith('https://me.twonly.eu/maxmustermnn#'));
  });
}

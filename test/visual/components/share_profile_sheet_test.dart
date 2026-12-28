import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
// ignore: depend_on_referenced_packages, share_plus only re-exports a part.
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:twonly/core/bridge/database.dart';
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
  int score = 0;

  @override
  Stream<int> crateBridgeDatabaseGroupsWatchGroupsTotalMedia({
    required DatabaseWatch control,
  }) => Stream.value(score);

  @override
  Future<Uint8List>
  crateBridgeWrapperSignalRustSignalGetUserPublicKey() async => Uint8List(33);

  @override
  Future<String?> crateBridgeApiRustApiCurrentUserAvatarPath() async => null;
}

class _Share extends SharePlatform {
  _Share(this.onShare);

  final void Function(ShareParams) onShare;

  @override
  Future<ShareResult> share(ShareParams params) async {
    onShare(params);
    return const ShareResult('', ShareResultStatus.success);
  }
}

void main() {
  final api = _Api();
  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  tearDown(locator.reset);

  Future<void> openSheet(
    WidgetTester tester, {
    required int score,
    Locale locale = const Locale('en'),
    bool hiddenFromUsernameSearch = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api.score = score;
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 42,
      username: 'maxmustermnn',
      displayName: 'Max Mustermann',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 192,
    )..hiddenFromUsernameSearch = hiddenFromUsernameSearch;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showShareProfileSheet(context),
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

  Future<void> swipe(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-250, 0), 1000);
    await tester.pumpAndSettle();
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('every option fits in $locale', (tester) async {
      await openSheet(tester, score: 1234, locale: locale);
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      for (final (index, poster) in [
        LinkPoster,
        QrCodePoster,
        ContactMePoster,
        ScorePoster,
      ].indexed) {
        pages.jumpToPage(index);
        await tester.pumpAndSettle();
        expect(find.byType(poster).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('the QR codes work without being found by the username', (
    tester,
  ) async {
    await openSheet(tester, score: 0, hiddenFromUsernameSearch: true);
    await swipe(tester);
    expect(
      tester.widget<QrCodePoster>(find.byType(QrCodePoster)).link,
      QrCodeUtils.usernameLink('maxmustermnn', publicKey: Uint8List(33)),
    );
    // The picture with nothing but the username would lead nowhere.
    await swipe(tester);
    expect(find.byType(ContactMePoster), findsNothing);
  });

  testWidgets('swiping sideways moves through the options', (tester) async {
    await openSheet(tester, score: 0);
    expect(find.widgetWithText(MyButton, 'Copy'), findsOneWidget);
    final height = tester.getSize(find.byType(ShareProfileSheet)).height;
    await swipe(tester);
    expect(find.text('Your QR code').hitTestable(), findsOneWidget);
    expect(find.widgetWithText(MyButton, 'Copy'), findsNothing);
    expect(tester.getCenter(find.text('Your QR code')).dx, 195);
    await swipe(tester);
    expect(
      find.text('Profile picture for other apps').hitTestable(),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(ShareProfileSheet)).height, height);
    // Without a score there is no further page.
    await swipe(tester);
    expect(find.byType(ScorePoster), findsNothing);
    expect(find.byType(ContactMePoster).hitTestable(), findsOneWidget);
  });

  testWidgets('the contact picture survives a circular crop', (tester) async {
    await openSheet(tester, score: 1);
    await swipe(tester);
    await swipe(tester);
    final poster = find.byType(ContactMePoster);
    final circle = tester.getRect(poster);
    expect(
      find.descendant(of: poster, matching: find.byType(QrImageView)),
      findsNothing,
    );
    final texts = find.descendant(of: poster, matching: find.byType(Text));
    for (final rect in [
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

  testWidgets('the score can be shared anonymously', (tester) async {
    await openSheet(tester, score: 77);
    for (var page = 0; page < 3; page++) {
      await swipe(tester);
    }
    Finder inPoster(Finder finder) =>
        find.descendant(of: find.byType(ScorePoster), matching: finder);
    expect(inPoster(find.byType(QrImageView)), findsOneWidget);
    expect(inPoster(find.textContaining('maxmustermnn')), findsOneWidget);

    await tester.tap(find.text('Show username and QR code'));
    await tester.pumpAndSettle();
    expect(inPoster(find.text('77')), findsOneWidget);
    expect(inPoster(find.byType(QrImageView)), findsNothing);
    expect(inPoster(find.textContaining('maxmustermnn')), findsNothing);

    String? sharedText;
    var shares = 0;
    final platform = SharePlatform.instance;
    addTearDown(() => SharePlatform.instance = platform);
    SharePlatform.instance = _Share((params) {
      shares++;
      sharedText = params.text;
    });
    await tester.tap(
      find.widgetWithText(MyButton, 'Share'),
      warnIfMissed: false,
    );
    await pumpNative(tester, until: () => shares == 1);
    expect(sharedText, isNull);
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

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge.dart'
    show AnyhowException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/localization/generated/app_localizations_en.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact.view.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/unwanted_requests_hint.comp.dart';
import 'package:twonly/src/visual/views/settings/privacy.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

class _Api extends NativeTestApi {
  /// What the server answers to a search or a changed setting.
  Object? error;
  final searches = <(String, List<int>?)>[];
  final discoverable = <bool>[];
  final usernames = <String>[];
  Future<void> Function()? onRefreshBanned;

  @override
  Future<void> crateBridgeApiRustApiRefreshBannedRequests() async =>
      onRefreshBanned?.call();

  @override
  Future<void> crateBridgeApiRustApiChangeUsername({
    required String username,
  }) async {
    if (error != null) throw error!;
    usernames.add(username);
  }

  @override
  Future<String?> crateBridgeApiRustApiCurrentUserAvatarPath() async => null;

  @override
  Future<FrbUserData> crateBridgeApiRustApiGetUserData({
    required String username,
    Uint8List? publicIdentityKey,
  }) async {
    searches.add((username, publicIdentityKey));
    if (error != null) throw error!;
    return FrbUserData(
      userId: 7,
      username: Uint8List.fromList(utf8.encode(username)),
      publicIdentityKey: Uint8List(33),
    );
  }

  @override
  Future<void> crateBridgeApiRustApiSetUsernameDiscoverable({
    required bool discoverable,
  }) async {
    if (error != null) throw error!;
    this.discoverable.add(discoverable);
  }
}

void main() {
  final api = _Api();
  final lang = AppLocalizationsEn();
  late Directory directory;

  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await TestDatabase.create();
    await locator.reset();
    directory = await Directory.systemTemp.createTemp('twonly-requests-');
    AppEnvironment.initTesting(customSupportDir: directory.path);
    locator.registerSingleton<UserService>(UserService());
    await UserService.save(
      testUserConfig(
        userId: 42,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: 'Free',
        currentSetupPage: null,
        appVersion: 192,
      ),
    );
    api
      ..error = null
      ..onRefreshBanned = null
      ..searches.clear()
      ..discoverable.clear()
      ..usernames.clear();
  });

  tearDown(() async {
    await locator.reset();
    await directory.delete(recursive: true);
    AppEnvironment.initTesting();
  });

  Future<void> open(WidgetTester tester, Widget view) async {
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsChangeProvider>(
        create: (_) => SettingsChangeProvider(),
        child: MaterialApp(
          theme: lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: view,
        ),
      ),
    );
  }

  /// Under load the native calls take longer than these pumps, [until] waits
  /// for their result.
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    if (until != null) await pumpNative(tester, until: until);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  /// Leaves the page, so that no timer of it outlives the test.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> request(WidgetTester tester, Iterable<int> ids) => runNative(
    tester,
    () async {
      for (final id in ids) {
        await testDatabase.customStatement(
          'INSERT INTO contacts(user_id, username, requested) '
          'VALUES (?, ?, 1)',
          [id, 'stranger$id'],
        );
      }
    },
  );

  Finder hint() => find.text(lang.unwantedRequestsHintTitle);

  testWidgets('more than four open requests offer to turn the search off', (
    tester,
  ) async {
    await request(tester, [1, 2, 3, 4]);
    await open(tester, const AddNewUserView());
    await settle(
      tester,
      until: () => find.text('stranger4').evaluate().isNotEmpty,
    );
    expect(find.text('stranger4'), findsOneWidget);
    expect(hint(), findsNothing);

    await request(tester, [5]);
    await pumpNative(tester, until: () => hint().evaluate().isNotEmpty);
    await tester.tap(find.text(lang.unwantedRequestsHintAction));
    await settle(tester, until: () => hint().evaluate().isEmpty);
    expect(api.discoverable, [false]);
    expect(userService.currentUser.hiddenFromUsernameSearch, isTrue);
    expect(hint(), findsNothing);
    await close(tester);
  });

  testWidgets('opening the requests hides those of banned users', (
    tester,
  ) async {
    await request(tester, [1, 2]);
    api.onRefreshBanned = () => testDatabase.customStatement(
      'UPDATE contacts SET banned = 1 WHERE user_id = 2',
    );
    await open(tester, const AddNewUserView());
    await settle(
      tester,
      until: () =>
          find.text('stranger1').evaluate().isNotEmpty &&
          find.text('stranger2').evaluate().isEmpty,
    );
    expect(find.text('stranger1'), findsOneWidget);
    expect(find.text('stranger2'), findsNothing);
    await close(tester);
  });

  testWidgets('the hint offers to change the username as well', (
    tester,
  ) async {
    await request(tester, [1, 2, 3, 4, 5]);
    await open(tester, const AddNewUserView());
    await pumpNative(tester, until: () => hint().evaluate().isNotEmpty);
    expect(find.text(lang.unwantedRequestsHintAction), findsOneWidget);

    Future<void> enter(String username, bool Function() done) async {
      await tester.tap(find.text(lang.unwantedRequestsHintChangeUsername));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, username);
      await tester.pump();
      await tester.tap(find.widgetWithText(MyButton, lang.save));
      await settle(tester, until: done);
    }

    api.error = AnyhowException('API error code 1003');
    await enter(
      'taken',
      () => find.text(lang.errorUsernameAlreadyTaken).evaluate().isNotEmpty,
    );
    expect(find.text(lang.errorUsernameAlreadyTaken), findsOneWidget);
    expect(userService.currentUser.username, 'me');
    expect(hint(), findsOneWidget);
    // The message covers the lower part of the page.
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);

    api.error = null;
    await enter('harder.2find', () => hint().evaluate().isEmpty);
    expect(api.usernames, ['harder.2find']);
    expect(userService.currentUser.username, 'harder.2find');
    expect(hint(), findsNothing);
    await close(tester);
  });

  testWidgets('declined requests count and the hint can be dismissed', (
    tester,
  ) async {
    await request(tester, [1, 2, 3, 4, 5]);
    await runNative(
      tester,
      () => testDatabase.customStatement(
        'INSERT INTO declined_contact_requests(contact_id, declined_at) '
        "SELECT user_id, strftime('%s', 'now') FROM contacts",
      ),
    );
    await runNative(
      tester,
      () => testDatabase.customStatement(
        'UPDATE contacts SET requested = 0, deleted_by_user = 1',
      ),
    );
    await open(tester, const AddNewUserView());
    await pumpNative(tester, until: () => hint().evaluate().isNotEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(UnwantedRequestsHintComp),
        matching: find.byType(IconButton),
      ),
    );
    await settle(tester, until: () => hint().evaluate().isEmpty);
    expect(hint(), findsNothing);
    expect(userService.currentUser.hideUnwantedRequestsHint, isTrue);
    expect(api.discoverable, isEmpty);
    await close(tester);
  });

  testWidgets('too many searches are not reported as an unknown name', (
    tester,
  ) async {
    for (final (code, message) in [
      (429, lang.searchUsernameTooMany),
      (1005, lang.searchUsernameNotFound),
    ]) {
      api.error = AnyhowException('API error code $code');
      await open(tester, AddNewUserView(key: ValueKey(code), username: 'bob'));
      await settle(
        tester,
        until: () => find.text(message).evaluate().isNotEmpty,
      );
      expect(find.text(message), findsOneWidget);
    }
    await close(tester);
  });

  testWidgets('only the name from a link is searched with its key', (
    tester,
  ) async {
    api.error = AnyhowException('API error code 1005');
    final key = Uint8List.fromList([1, 2, 3]);
    await open(tester, AddNewUserView(username: 'bob', publicKey: key));
    await settle(tester, until: () => api.searches.length == 1);
    await tester.enterText(find.byType(TextField), 'carol');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, until: () => api.searches.length == 2);
    expect(api.searches, [('bob', key), ('carol', null)]);
    await close(tester);
  });

  testWidgets('the setting only changes once the server confirmed', (
    tester,
  ) async {
    await open(tester, const PrivacyView());
    await settle(tester);
    final setting = find.widgetWithText(
      ListTile,
      lang.settingsUsernameDiscoverable,
    );
    bool isOn() => tester
        .widget<Switch>(
          find.descendant(of: setting, matching: find.byType(Switch)),
        )
        .value;
    expect(isOn(), isTrue);

    api.error = AnyhowException('Not connected');
    await tester.tap(setting);
    await settle(
      tester,
      until: () => find.text(lang.errorInternalError).evaluate().isNotEmpty,
    );
    expect(isOn(), isTrue);
    expect(find.text(lang.errorInternalError), findsOneWidget);

    api.error = null;
    await tester.tap(setting);
    await settle(tester, until: () => !isOn());
    expect(isOn(), isFalse);
    expect(api.discoverable, [false]);
    await close(tester);
  });
}

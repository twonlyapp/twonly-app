import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/components/add_contact_sheet.comp.dart';
import 'package:twonly/src/visual/components/link_trust_dialog.comp.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

final _linkKey = Uint8List.fromList(List.filled(33, 5));
final _otherKey = Uint8List.fromList(List.filled(33, 6));

/// A server that always answers with the key from the link.
class _LinkApi extends NativeTestApi {
  Uint8List? sessionKey;
  Uint8List? keyOfNewSession;
  int requests = 0;

  @override
  Future<FrbUserData> crateBridgeApiRustApiGetUserData({
    required String username,
    Uint8List? publicIdentityKey,
  }) async => FrbUserData(
    userId: 7,
    username: Uint8List.fromList(utf8.encode(username)),
    publicIdentityKey: _linkKey,
  );

  @override
  Future<bool> crateBridgeApiRustApiTryRequestContactById({
    required int contactId,
    required List<int> expectedPublicKey,
  }) async {
    requests++;
    sessionKey = keyOfNewSession;
    return keyOfNewSession != null;
  }

  @override
  Future<Uint8List?> crateBridgeWrapperSignalRustSignalGetContactPublicKey({
    required int contactId,
  }) async => sessionKey;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _LinkApi();

  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  setUp(() async {
    await TestDatabase.create();
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 42,
      username: 'me',
      displayName: 'Me',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 192,
    );
    api
      ..sessionKey = null
      ..keyOfNewSession = null
      ..requests = 0;
  });
  tearDown(locator.reset);

  Future<List<String>> evidence(WidgetTester tester) async {
    final rows = await runNative(
      tester,
      () => testDatabase
          .customSelect(
            'SELECT type FROM key_verifications ORDER BY verification_id',
          )
          .get(),
    );
    return rows.map((row) => row.read<String>('type')).toList();
  }

  Future<void> openLink(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsChangeProvider>(
        create: (_) => SettingsChangeProvider(),
        child: MaterialApp(
          theme: lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AddNewUserView(username: 'alice', publicKey: _linkKey),
        ),
      ),
    );
  }

  bool dialogShown() => find.byType(LinkTrustDialog).evaluate().isNotEmpty;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
  }

  Future<void> addFriend(WidgetTester tester) => runNative(
    tester,
    () => testDatabase.customStatement(
      "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'alice', 1)",
    ),
  );

  Future<void> confirmAdding(WidgetTester tester) async {
    await pumpNative(
      tester,
      until: () => find.byType(AddContactSheet).evaluate().isNotEmpty,
    );
    await settle(tester);
    Navigator.of(tester.element(find.byType(AddContactSheet))).pop(true);
    await pumpNative(tester, until: () => api.requests == 1);
    await settle(tester);
  }

  testWidgets('a link cannot verify a friend whose session uses another key', (
    tester,
  ) async {
    await addFriend(tester);
    api.sessionKey = _otherKey;
    await openLink(tester);
    await settle(tester);
    expect(
      find.text(
        AppLocalizations.of(
          tester.element(find.byType(AddNewUserView)),
        )!.searchUsernameAlreadyFriend('alice'),
      ),
      findsOneWidget,
    );
    expect(dialogShown(), isFalse);
    expect(await evidence(tester), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a link verifies a friend whose session uses its key', (
    tester,
  ) async {
    await addFriend(tester);
    api.sessionKey = _linkKey;
    await openLink(tester);
    await pumpNative(tester, until: dialogShown);
    await settle(tester);
    Navigator.of(tester.element(find.byType(LinkTrustDialog))).pop(true);
    await settle(tester);
    expect(await evidence(tester), ['link']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed request leaves no verification behind', (
    tester,
  ) async {
    await openLink(tester);
    await confirmAdding(tester);
    expect(dialogShown(), isFalse);
    expect(await evidence(tester), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a new contact is verified once the session exists', (
    tester,
  ) async {
    api.keyOfNewSession = _linkKey;
    await openLink(tester);
    await confirmAdding(tester);
    expect(dialogShown(), isTrue);
    expect(await evidence(tester), isEmpty);
    Navigator.of(tester.element(find.byType(LinkTrustDialog))).pop(true);
    await settle(tester);
    expect(await evidence(tester), ['link']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a shared contact counts only if the sender verified them', (
    tester,
  ) async {
    await addFriend(tester);
    await runNative(tester, () async {
      await testDatabase.customStatement(
        "INSERT INTO contacts(user_id, username, accepted) VALUES (8, 'bob', 1)",
      );
      await testDatabase.customStatement(
        "INSERT INTO key_verifications(contact_id, type) VALUES (8, 'manual')",
      );
    });
    api.sessionKey = _linkKey;
    for (final personallyVerified in [false, true]) {
      await runNative(
        tester,
        () => KeyVerificationService.verifySharedContact(
          contactId: 7,
          sharedPublicIdentityKey: _linkKey,
          personallyVerified: personallyVerified,
          senderId: 8,
        ),
      );
      expect(await evidence(tester), [
        'manual',
        if (personallyVerified) 'contactSharedByVerified',
      ]);
    }
  });
}

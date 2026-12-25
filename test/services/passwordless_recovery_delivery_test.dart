import 'dart:convert';
import 'dart:io';

import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/core/user_config.dart' hide ThemeMode;
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/keyvalue.keys.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/json/onboarding_state.model.dart';
import 'package:twonly/src/model/protobuf/client/generated/passwordless_recovery.pb.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/services/passwordless_recovery.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/keyvalue.dart';
import 'package:twonly/src/visual/views/settings/backup/passwordless_recovery/help_a_friend.passwordless_recovery.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

UserConfig _user() => testUserConfig(
  userId: 1,
  username: 'me',
  displayName: 'Me',
  subscriptionPlan: 'Free',
  currentSetupPage: null,
  appVersion: 100,
);

class _RecoveryApi extends NativeTestApi {
  UserConfig config = _user();
  List<Contact> contactsWhenEnabled = [];
  int heartbeats = 0;
  List<FrbPasswordlessNotificationMessage> messages = [];
  List<int> excludedMessageIds = [];
  Error? checkError;

  @override
  Future<UserConfig?> crateBridgeUserConfigUserConfigApiLoad() async => config;

  @override
  UserConfig crateBridgeUserConfigUserConfigApiClone({
    required UserConfig config,
  }) => _user()..passwordLessRecovery = config.passwordLessRecovery;

  @override
  Future<UserConfig> crateBridgeUserConfigUserConfigApiUpdate({
    required UserConfig base,
    required UserConfig config,
  }) async {
    if (config.passwordLessRecovery != null) {
      contactsWhenEnabled = await rust_contacts.listContacts(
        input: db_contacts.ContactQuery(
          filter: db_contacts.ContactFilter.all,
          ids: Int64List(0),
        ),
        transaction: currentDatabaseSession(),
      );
    }
    return this.config = config;
  }

  @override
  Future<Uint8List>
  crateBridgeWrapperKeyManagerRustKeyManagerSerialize() async =>
      Uint8List.fromList([42]);

  @override
  Future<List<Uint8List>> crateBridgeWrapperRustUtilsGenerateShares({
    required List<int> secret,
    required int total,
    required int threshold,
  }) async =>
      List.generate(total, (index) => Uint8List.fromList([index + 1, 42]));

  @override
  Future<void>
  crateBridgeApiRustApiPerformPasswordlessRecoveryHeartbeat() async {
    heartbeats++;
  }

  @override
  Future<List<FrbPasswordlessNotificationMessage>>
  crateBridgeApiRustApiCheckForPasswordlessNotification({
    required String notificationId,
    required List<int> downloadAuthToken,
    required Int64List alreadyReceivedMessageIds,
  }) async {
    if (checkError case final error?) throw error;
    excludedMessageIds = alreadyReceivedMessageIds
        .map((id) => id.toInt())
        .toList();
    return messages
        .where((message) => !excludedMessageIds.contains(message.id))
        .toList();
  }

  Future<bool> Function() verifyRecoveredIdentity = () async => true;

  @override
  Future<bool> crateBridgeApiRustApiVerifyRecoveredIdentity({
    required PlatformInt64 userId,
    required List<int> serializedKeyManager,
  }) => verifyRecoveredIdentity();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _RecoveryApi();
  late Directory directory;
  final key = List<int>.filled(32, 42);
  String link(String id) =>
      '${PasswordlessRecoveryService.linkPrefix}$id/${base64Url.encode(key)}';

  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  setUp(() async {
    await locator.reset();
    await TestDatabase.create();
    locator.registerSingleton<UserService>(UserService());
    api
      ..config = _user()
      ..contactsWhenEnabled = []
      ..heartbeats = 0
      ..messages = []
      ..checkError = null
      ..verifyRecoveredIdentity = () async => true;
    userService.currentUser = api.config;
    directory = Directory.systemTemp.createTempSync(
      'twonly-recovery-delivery-',
    );
    AppEnvironment.initTesting(
      customSupportDir: directory.path,
      customCacheDir: directory.path,
    );
  });
  tearDown(() async {
    await locator.reset();
    directory.deleteSync(recursive: true);
  });

  test('every trusted friend has a share before recovery is enabled', () async {
    for (final id in [2, 3, 4]) {
      await testDatabase.insert(
        ContactPatch(userId: id, username: 'friend_$id'),
      );
    }
    final success =
        await PasswordlessRecoveryService.enablePasswordlessRecovery(
          trustedFriendIds: [2, 3, 4],
          secondFactorType: SecondFactorType.none,
          secondFactorValue: '',
          threshold: 2,
        );
    expect(success, isTrue);
    expect(api.contactsWhenEnabled, hasLength(3));
    expect(
      api.contactsWhenEnabled.every(
        (contact) =>
            contact.recoveryIsTrustedFriend &&
            contact.recoverySecretShare != null,
      ),
      isTrue,
    );
    expect(api.heartbeats, 1);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: rootNavigatorKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
  }

  testWidgets('recovery link can be reopened after cancelling', (tester) async {
    await pumpApp(tester);
    final url = link('retry');
    await PasswordlessRecoveryService.handleRecoveryLink(url);
    await tester.pumpAndSettle();
    expect(find.byType(HelpAFriendPasswordlessRecoveryView), findsOneWidget);
    // Duplicate platform intents must not stack screens.
    await PasswordlessRecoveryService.handleRecoveryLink(url);
    rootNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(HelpAFriendPasswordlessRecoveryView), findsNothing);
    await PasswordlessRecoveryService.handleRecoveryLink(url);
    await tester.pumpAndSettle();
    expect(find.byType(HelpAFriendPasswordlessRecoveryView), findsOneWidget);
    rootNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a delivery before navigation is ready does not consume the link',
    (tester) async {
      final url = link('startup');
      await PasswordlessRecoveryService.handleRecoveryLink(url);
      await pumpApp(tester);
      await PasswordlessRecoveryService.handleRecoveryLink(url);
      await tester.pumpAndSettle();
      expect(find.byType(HelpAFriendPasswordlessRecoveryView), findsOneWidget);
      rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'invalid encryption keys do not prevent a corrected link opening',
    (tester) async {
      await pumpApp(tester);
      for (final suffix in [
        '%',
        base64Url.encode([42]),
      ]) {
        await PasswordlessRecoveryService.handleRecoveryLink(
          '${PasswordlessRecoveryService.linkPrefix}corrected/$suffix',
        );
      }
      await PasswordlessRecoveryService.handleRecoveryLink(link('corrected'));
      await tester.pumpAndSettle();
      expect(find.byType(HelpAFriendPasswordlessRecoveryView), findsOneWidget);
      rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'polling receives multiple helpers and excludes only received message IDs',
    () async {
      final state = OnboardingState(
        notificationId: 'multiple',
        downloadAuthToken: key,
        encryptionKey: key,
        serverRegistered: true,
      );
      for (final id in [2, 3]) {
        final plaintext = TrustedFriendShare(
          trustedFriend: TrustedFriendShare_User(
            userId: Int64(id),
            displayName: 'Friend $id',
          ),
          shareUser: TrustedFriendShare_User(
            userId: Int64(1),
            displayName: 'Me',
          ),
          threshold: 2,
          sharedSecretData: [id, 42],
        ).writeToBuffer();
        final box = await Xchacha20.poly1305Aead().encrypt(
          plaintext,
          secretKey: SecretKey(key),
        );
        api.messages.add(
          FrbPasswordlessNotificationMessage(
            id: id,
            encryptedMessage: EncryptedEnvelope(
              encryptedData: box.cipherText,
              iv: box.nonce,
              mac: box.mac.bytes,
            ).writeToBuffer(),
          ),
        );
      }
      expect(
        await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
          state,
        ),
        RecoveryPollResult.updated,
      );
      expect(
        state.receivedShares.map((share) => share.trustedFriendDisplayName),
        ['Friend 2', 'Friend 3'],
      );
      expect(
        await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
          state,
        ),
        RecoveryPollResult.unchanged,
      );
      expect(api.excludedMessageIds, [2, 3]);
      expect(state.receivedShares, hasLength(2));
    },
  );

  test('polling remembers messages that are no usable share', () async {
    final state = OnboardingState(
      notificationId: 'unusable',
      downloadAuthToken: key,
      encryptionKey: key,
      serverRegistered: true,
    );
    final box = await Xchacha20.poly1305Aead().encrypt(
      TrustedFriendShare(
        trustedFriend: TrustedFriendShare_User(userId: Int64(2)),
        shareUser: TrustedFriendShare_User(userId: Int64(1)),
        threshold: 1,
        sharedSecretData: [1, 42],
      ).writeToBuffer(),
      secretKey: SecretKey(key),
    );
    api.messages = [
      FrbPasswordlessNotificationMessage(
        id: 7,
        encryptedMessage: EncryptedEnvelope(
          encryptedData: box.cipherText,
          iv: box.nonce,
          mac: box.mac.bytes,
        ).writeToBuffer(),
      ),
      FrbPasswordlessNotificationMessage(
        id: 8,
        encryptedMessage: Uint8List.fromList([1, 2, 3]),
      ),
    ];

    expect(
      await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
        state,
      ),
      RecoveryPollResult.updated,
    );
    expect(state.receivedShares, isEmpty);
    expect(state.ignoredMessageIds, [7, 8]);

    expect(
      await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
        state,
      ),
      RecoveryPollResult.unchanged,
    );
    expect(api.excludedMessageIds, [7, 8]);
  });

  test('polling reports a link the server purged as expired', () async {
    final state = OnboardingState(
      notificationId: 'purged',
      downloadAuthToken: key,
      encryptionKey: key,
      serverRegistered: true,
    );

    api.checkError = StateError('API error code 1037');
    expect(
      await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
        state,
      ),
      RecoveryPollResult.expired,
    );

    // Being offline is no reason to throw the session away.
    api.checkError = StateError('connection closed');
    expect(
      await PasswordlessRecoveryService.checkAndStorePasswordlessMessages(
        state,
      ),
      RecoveryPollResult.unchanged,
    );
  });

  test('a recovery link expires with the server after seven days', () {
    final startedAt = DateTime(2026, 10, 1, 12);
    final state = OnboardingState()..recoveryStartedAt = startedAt;

    expect(
      PasswordlessRecoveryService.isRecoverySessionExpired(
        state,
        now: startedAt.add(const Duration(days: 6, hours: 23)),
      ),
      isFalse,
    );
    expect(
      PasswordlessRecoveryService.isRecoverySessionExpired(
        state,
        now: startedAt.add(const Duration(days: 7)),
      ),
      isTrue,
    );
    expect(
      PasswordlessRecoveryService.isRecoverySessionExpired(OnboardingState()),
      isFalse,
    );
  });

  _recoveredKeyTests(api);

  test('starting over forgets the link and everything received', () async {
    final share = ReceivedRecoveryShare(
      messageId: 1,
      trustedFriendDisplayName: 'Friend',
      myDisplayName: 'Me',
      myUserId: 1,
      myAvatarSvg: null,
      threshold: 2,
      sharedSecretDataBytes: [1, 42],
    );
    final state =
        OnboardingState(
            hasStartedPasswordlessRecovery: true,
            notificationId: 'old',
            downloadAuthToken: key,
            encryptionKey: key,
            serverRegistered: true,
            emailRecoveryRequested: true,
          )
          ..receivedShares = [share]
          ..ignoredMessageIds = [2]
          ..recoveryStartedAt = DateTime(2026, 10, 3);
    await KeyValueStore.put(KeyValueKeys.onboardingState, state.toJson());

    await PasswordlessRecoveryService.resetRecoverySession(state);

    final stored = await KeyValueStore.getModel<OnboardingState>(
      KeyValueKeys.onboardingState,
    );
    for (final s in [state, stored]) {
      expect(s.hasStartedPasswordlessRecovery, isTrue);
      expect(s.notificationId, isNull);
      expect(s.downloadAuthToken, isNull);
      expect(s.encryptionKey, isNull);
      expect(s.serverRegistered, isFalse);
      expect(s.emailRecoveryRequested, isFalse);
      expect(s.receivedShares, isEmpty);
      expect(s.ignoredMessageIds, isEmpty);
      expect(s.recoveryStartedAt, isNull);
    }
  });
}

void _recoveredKeyTests(_RecoveryApi api) {
  final keys = Uint8List.fromList([1, 2, 3]);

  test('recovered keys are accepted when the server confirms them', () async {
    api.verifyRecoveredIdentity = () async => true;
    expect(
      await PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
      isTrue,
    );
  });

  test('recovered keys are rejected when the server refuses them', () async {
    api.verifyRecoveredIdentity = () async => false;
    expect(
      await PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
      isFalse,
    );
  });

  test(
    'recovery can proceed with a server predating VerifyLoginToken',
    () async {
      api.verifyRecoveredIdentity = () async =>
          throw StateError('API error code ${ErrorCode.BadRequest.value}');
      expect(
        await PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
        isTrue,
      );
    },
  );

  test('recovered keys are not accepted on a connection error', () async {
    api.verifyRecoveredIdentity = () async =>
        throw StateError('connection closed');
    await expectLater(
      PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
      throwsStateError,
    );
  });

  test('a deleted account is not mistaken for wrong keys', () async {
    api.verifyRecoveredIdentity = () async =>
        throw StateError('API error code ${ErrorCode.UserIdNotFound.value}');
    await expectLater(
      PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
      throwsStateError,
    );
  });

  test('other server errors during key verification propagate', () async {
    api.verifyRecoveredIdentity = () async =>
        throw StateError('API error code ${ErrorCode.InternalError.value}');
    await expectLater(
      PasswordlessRecoveryService.recoveredKeysBelongTo(1, keys),
      throwsStateError,
    );
  });
}

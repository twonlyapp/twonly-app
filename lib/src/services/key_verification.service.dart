import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/key_verifications.dart'
    as rust_key_verifications;
import 'package:twonly/core/bridge/wrapper/signal.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/contact_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart'
    as pb;
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/verification_success_dialog.comp.dart';
import 'package:twonly/src/visual/views/home.view.dart';

class KeyVerificationService {
  static final StreamController<void> _verificationSuccessCloseController =
      StreamController<void>.broadcast();

  static Stream<void> get onVerificationSuccessClose =>
      _verificationSuccessCloseController.stream;

  static void notifyVerificationSuccessClose() {
    _verificationSuccessCloseController.add(null);
  }

  static void closeVerificationFlows(BuildContext context) {
    Navigator.popUntil(context, (route) {
      final name = route.settings.name;
      if (name == null) return false;
      return !name.contains('qr_scanner') && !name.contains('verifybadge');
    });
  }

  static Future<List<int>> getNewSecretVerificationToken() async {
    final token = getRandomUint8List(16);
    await rust_key_verifications.insertVerificationToken(
      token: token,
      transaction: currentDatabaseSession(),
    );
    return token.toList();
  }

  static Future<void> handleScannedVerificationToken(
    int contactId,
    Uint8List contactPubKey,
    List<int> secretToken,
  ) async {
    Log.info('Notifying verified user using the secret token');

    final calculatedMac = await _createVerificationBytes(
      contactId,
      contactPubKey,
      secretToken,
      false,
    );

    await RustApi.sendEncryptedContent(
      contactId: contactId,
      content: pb.EncryptedContent(
        keyVerificationProof: pb.EncryptedContent_KeyVerificationProof(
          calculatedMac: calculatedMac,
        ),
      ).writeToBuffer(),
    );
  }

  /// How long a scan waits for the other side to accept. Rust drops the
  /// acceptance notification for a slightly shorter time, see
  /// `SCAN_POPUP_SECONDS`, because the popup takes its place.
  static const Duration connectTimeout = Duration(seconds: 8);

  /// Shows the popup once a contact requested through a QR link accepts.
  static Future<void> showOnceConnected(int contactId) async {
    final contact = await waitUntilConnected(contactId);
    final context = rootNavigatorKey.currentContext;
    if (contact == null || context == null || !context.mounted) return;
    final action = await VerificationSuccessDialog.show(
      context,
      contact,
      offerChat: true,
    );
    if (action == VerificationSuccessAction.openChat) await openChat(contact);
  }

  /// Resolves to the contact as soon as both sides are connected, or to null
  /// when that did not happen within [timeout].
  static Future<Contact?> waitUntilConnected(
    int contactId, {
    Duration timeout = connectTimeout,
  }) async {
    final connected = Completer<Contact?>();
    void finish(Contact? contact) {
      if (!connected.isCompleted) connected.complete(contact);
    }

    final subscription =
        watchRustDatabase(
          (control) => rust_contacts.watchContacts(
            input: ContactQuery(
              filter: ContactFilter.ids,
              ids: Int64List.fromList([contactId]),
            ),
            control: control,
          ),
        ).listen(
          (rows) {
            final contact = rows.firstOrNull;
            if (contact != null &&
                VerificationSuccessDialog.isConnected(contact)) {
              finish(contact);
            }
          },
          onError: (Object error) {
            Log.warn('Could not watch for the contact acceptance: $error');
            finish(null);
          },
          onDone: () => finish(null),
        );
    final timer = Timer(timeout, () => finish(null));
    try {
      return await connected.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
    }
  }

  /// Opens the chat on top of the chat list, closing whatever flow (scanner,
  /// QR code sheet) led to the verification.
  static Future<void> openChat(Contact contact) async {
    try {
      final group = await rust_groups
          .listGroups(
            input: GroupQuery(
              filter: GroupFilter.directContact,
              contactId: contact.userId,
            ),
            transaction: currentDatabaseSession(),
          )
          .then((rows) => rows.firstOrNull);
      if (group == null) {
        Log.warn('No direct chat exists for the verified contact');
        return;
      }
      // Sheets are no pages, so the router would leave them on the stack.
      rootNavigatorKey.currentState?.popUntil(
        (route) => route.settings is Page,
      );
      routerProvider.go(Routes.chatsMessages(group.groupId), extra: group);
      HomeViewState.streamHomeViewPageIndex.add(0);
    } catch (error) {
      Log.error('Could not open the chat of the verified contact: $error');
    }
  }

  /// Someone else scanned the QR code of this user.
  static Future<void> handleVerificationSucceeded(int fromUserId) async {
    // Rust reports the proof just before it commits the acceptance.
    final contact =
        await waitUntilConnected(
          fromUserId,
          timeout: const Duration(seconds: 2),
        ) ??
        await rust_contacts.getContact(
          id: fromUserId,
          transaction: currentDatabaseSession(),
        );
    final context = rootNavigatorKey.currentContext;
    if (context != null && context.mounted && contact != null) {
      unawaited(_showScannedDialog(context, contact));
    }
  }

  static Future<void> _showScannedDialog(
    BuildContext context,
    Contact contact,
  ) async {
    final action = await VerificationSuccessDialog.show(
      context,
      contact,
      // An older code verifies the contact without connecting both sides.
      message: VerificationSuccessDialog.isConnected(contact)
          ? null
          : context.lang.secretQrTokenVerifiedSnackbar(
              getContactDisplayName(contact),
            ),
      offerChat: true,
    );
    if (action == VerificationSuccessAction.openChat) {
      await openChat(contact);
    } else {
      notifyVerificationSuccessClose();
    }
  }

  /// Whether [publicKey] is the key our session with the contact uses. The key
  /// the server returns proves nothing: it could answer with the expected one
  /// while the session was set up with another.
  static Future<bool> isSessionKey(int contactId, List<int> publicKey) async {
    final sessionKey = await RustSignal.getContactPublicKey(
      contactId: contactId,
    );
    return sessionKey != null &&
        sessionKey.isNotEmpty &&
        sessionKey.equals(publicKey);
  }

  /// [personallyVerified] is the sender's statement that they verified the
  /// key. Without it, sharing the contact does not vouch for them.
  static Future<void> verifySharedContact({
    required int contactId,
    required List<int> sharedPublicIdentityKey,
    required bool personallyVerified,
    required int senderId,
  }) async {
    if (contactId == senderId || contactId == userService.currentUser.userId) {
      return;
    }

    if (sharedPublicIdentityKey.isEmpty) {
      Log.info('Shared contact $contactId carries no public key');
      return;
    }
    final publicIdentityKey = await RustSignal.getContactPublicKey(
      contactId: contactId,
    );
    if (publicIdentityKey == null) {
      Log.info('No public key stored for contact $contactId');
      return;
    }

    if (publicIdentityKey.equals(sharedPublicIdentityKey)) {
      if (!personallyVerified) {
        Log.info('$senderId does not vouch for the shared contact $contactId');
        return;
      }
      Log.info('Checking verification for a contact shared by $senderId');
      await rust_key_verifications.changeKeyVerification(
        contact: contactId,
        kind: VerificationType.contactSharedByVerified.name,
        verifiedBy: senderId,
        updateDiscovery: userService.currentUser.isUserDiscoveryEnabled,
        verifiedAt: clock.now().millisecondsSinceEpoch,
        callbackId: isolateCallbackId,
        transaction: currentDatabaseSession(),
      );
    } else {
      Log.error('Public identity keys do not match for contact $contactId');
    }
  }
}

Future<List<int>> _createVerificationBytes(
  int contactId,
  Uint8List contactPubKey,
  List<int> secretToken,
  bool verifying,
) async {
  final bytes = <int>[];

  final userPublicKey = await RustSignal.getUserPublicKey();

  final ownBytes = [
    ..._userIdToLeBytes(userService.currentUser.userId),
    ...userPublicKey,
  ];

  final contactBytes = [..._userIdToLeBytes(contactId), ...contactPubKey];

  if (verifying) {
    bytes
      ..addAll(ownBytes)
      ..addAll(contactBytes);
  } else {
    bytes
      ..addAll(contactBytes)
      ..addAll(ownBytes);
  }

  final hmac = Hmac.sha256();
  final mac = await hmac.calculateMac(
    Uint8List.fromList(bytes),
    secretKey: SecretKey(secretToken),
  );

  return mac.bytes;
}

List<int> _userIdToLeBytes(int userId) {
  final byteData = ByteData(8)..setInt64(0, userId, Endian.little);
  return byteData.buffer.asUint8List();
}

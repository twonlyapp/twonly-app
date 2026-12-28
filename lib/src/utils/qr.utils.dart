import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart' show ListExtensions;
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/key_verifications.dart'
    as rust_key_verifications;
import 'package:twonly/core/bridge/wrapper/signal.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/contact_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/qr.pb.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';

enum QrCodeLinkStatus {
  invalid,
  ownProfile,
  newContact,
  contactRequested,
  verified,
  keyMismatch,
  missingSession,
  error,
}

class QrCodeLinkResult {
  const QrCodeLinkResult({
    required this.status,
    this.profile,
    this.contact,
  });

  final QrCodeLinkStatus status;
  final PublicProfile? profile;
  final Contact? contact;
}

class QrCodeUtils {
  static String linkPrefix = 'https://me.twonly.eu/qr/#';

  /// The link to the profile of [username]. Without [publicKey] it only adds
  /// them, with it a friend can also verify them.
  static String usernameLink(String username, {List<int>? publicKey}) {
    final link = 'https://me.twonly.eu/$username';
    return publicKey == null ? link : '$link#${base64Url.encode(publicKey)}';
  }

  static bool hasFreshVerificationToken(PublicProfile profile) {
    if (!profile.hasTimestamp() ||
        profile.secretVerificationToken.length != 16) {
      return false;
    }
    final age = clock.now().millisecondsSinceEpoch - profile.timestamp.toInt();
    return age >= 0 && age <= const Duration(minutes: 5).inMilliseconds;
  }

  static Future<String> publicProfileLink() async {
    final publicIdentityKey = await RustSignal.getUserPublicKey();
    final secretVerificationToken =
        await KeyVerificationService.getNewSecretVerificationToken();

    final publicProfile = PublicProfile(
      userId: Int64(userService.currentUser.userId),
      username: userService.currentUser.username,
      publicIdentityKey: publicIdentityKey,
      secretVerificationToken: secretVerificationToken,
      timestamp: Int64(clock.now().millisecondsSinceEpoch),
    );

    final data = publicProfile.writeToBuffer();

    final qrEnvelope = QREnvelope(
      type: QREnvelope_Type.PUBLIC_PROFILE,
      data: data,
    );

    final bytes = qrEnvelope.writeToBuffer();
    final urlSafeBase64 = base64Url.encode(bytes);

    final link = '$linkPrefix$urlSafeBase64';
    if (kDebugMode) Log.info(link);
    return link;
  }

  static Future<QrCodeLinkResult> handleQrCodeLink(
    String link,
  ) async {
    late PublicProfile profile;

    try {
      final bytes = base64Url.decode(link.replaceFirst(linkPrefix, ''));
      final envelope = QREnvelope.fromBuffer(bytes);
      if (envelope.type != QREnvelope_Type.PUBLIC_PROFILE) {
        return const QrCodeLinkResult(status: QrCodeLinkStatus.invalid);
      }
      profile = PublicProfile.fromBuffer(envelope.data);
    } catch (e) {
      Log.error(e);
      return const QrCodeLinkResult(status: QrCodeLinkStatus.invalid);
    }

    try {
      final contact = await rust_contacts.getContact(
        id: profile.userId.toInt(),
        transaction: currentDatabaseSession(),
      );

      if (profile.userId.toInt() == userService.currentUser.userId) {
        return QrCodeLinkResult(
          status: QrCodeLinkStatus.ownProfile,
          profile: profile,
        );
      }

      if ((contact == null || (!contact.accepted && !contact.blocked)) &&
          hasFreshVerificationToken(profile)) {
        if (contact != null) {
          final storedPublicKey = await RustSignal.getContactPublicKey(
            contactId: contact.userId,
          );
          if (storedPublicKey != null &&
              !profile.publicIdentityKey.equals(storedPublicKey.toList())) {
            return QrCodeLinkResult(
              status: QrCodeLinkStatus.keyMismatch,
              profile: profile,
              contact: contact,
            );
          }
        }
        // The token owner validates the proof and sends an acceptance. The
        // normal incoming acceptance creates our chat only after validation.
        final success = await addNewContactFromPublicProfile(profile);
        return QrCodeLinkResult(
          status: success
              ? QrCodeLinkStatus.contactRequested
              : QrCodeLinkStatus.error,
          profile: profile,
        );
      }
      if (contact == null) {
        return QrCodeLinkResult(
          status: QrCodeLinkStatus.newContact,
          profile: profile,
        );
      }

      final storedPublicKey = await RustSignal.getContactPublicKey(
        contactId: contact.userId,
      );
      if (storedPublicKey == null) {
        return QrCodeLinkResult(
          status: QrCodeLinkStatus.missingSession,
          profile: profile,
          contact: contact,
        );
      }

      if (!profile.publicIdentityKey.equals(storedPublicKey.toList())) {
        return QrCodeLinkResult(
          status: QrCodeLinkStatus.keyMismatch,
          profile: profile,
          contact: contact,
        );
      }

      var useSecretVerificationToken = profile.hasSecretVerificationToken();
      if (profile.hasTimestamp()) {
        // Only notify the scanned user if the QR code was generated within the last 10 minutes.
        final timestamp = DateTime.fromMillisecondsSinceEpoch(
          profile.timestamp.toInt(),
        );
        final tenMinutesAgo = clock.now().subtract(const Duration(minutes: 10));
        if (timestamp.isBefore(tenMinutesAgo)) {
          useSecretVerificationToken = false;
        }
      }
      if (useSecretVerificationToken) {
        unawaited(
          KeyVerificationService.handleScannedVerificationToken(
            contact.userId,
            storedPublicKey,
            profile.secretVerificationToken,
          ),
        );
      }
      await rust_key_verifications.changeKeyVerification(
        contact: contact.userId,
        kind: VerificationType.qrScanned.name,
        updateDiscovery: userService.currentUser.isUserDiscoveryEnabled,
        verifiedAt: clock.now().millisecondsSinceEpoch,
        callbackId: isolateCallbackId,
        transaction: currentDatabaseSession(),
      );
      return QrCodeLinkResult(
        status: QrCodeLinkStatus.verified,
        profile: profile,
        contact: contact,
      );
    } catch (e) {
      Log.error('Failed to verify QR-code profile: $e');
      return QrCodeLinkResult(
        status: QrCodeLinkStatus.error,
        profile: profile,
      );
    }
  }
}

Future<bool> addNewContactFromPublicProfile(PublicProfile profile) async {
  try {
    // The contact row has to exist before the session is established: Rust
    // marks the contact as `v2` while processing the prekey bundle, and the
    // contact request is queued against this row. Adding the contact
    // afterwards would leave it on the `v1` default, which makes every
    // message to it refetch a prekey bundle first.
    final added = await rust_contacts.upsertContact(
      patch: ContactPatch(
        username: profile.username,
        userId: profile.userId.toInt(),
        requested: false,
        blocked: false,
        deletedByUser: false,
      ),
      transaction: currentDatabaseSession(),
    );

    if (!await RustApi.tryRequestContactById(
      contactId: profile.userId.toInt(),
      expectedPublicKey: Uint8List.fromList(profile.publicIdentityKey),
    )) {
      return false;
    }

    if (added > 0) {
      // The user was added via the profile scanned from the QR code so the scanned public key was used.
      await rust_key_verifications.changeKeyVerification(
        contact: profile.userId.toInt(),
        kind: VerificationType.qrScanned.name,
        updateDiscovery: userService.currentUser.isUserDiscoveryEnabled,
        verifiedAt: clock.now().millisecondsSinceEpoch,
        callbackId: isolateCallbackId,
        transaction: currentDatabaseSession(),
      );

      if (profile.hasSecretVerificationToken()) {
        await KeyVerificationService.handleScannedVerificationToken(
          profile.userId.toInt(),
          Uint8List.fromList(profile.publicIdentityKey),
          profile.secretVerificationToken,
        );
      }
    }
    return true;
  } catch (e) {
    Log.error('Failed to establish session and send contact request: $e');
    return false;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/key_verifications.dart'
    as rust_key_verifications;
import 'package:twonly/core/bridge/database/user_discovery.dart'
    as rust_user_discovery;
import 'package:twonly/core/bridge/wrapper/signal.dart';
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/contact_enums.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/services/api/rust_api_result.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/add_contact_sheet.comp.dart';
import 'package:twonly/src/visual/components/link_trust_dialog.comp.dart';
import 'package:twonly/src/visual/components/profile_qr_code.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/friend_suggestions.comp.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/open_requests_list.comp.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/unwanted_requests_hint.comp.dart';

class AddNewUserView extends StatefulWidget {
  const AddNewUserView({
    this.username,
    this.publicKey,
    super.key,
  });

  final String? username;
  final Uint8List? publicKey;

  @override
  State<AddNewUserView> createState() => _SearchUsernameView();
}

class _SearchUsernameView extends State<AddNewUserView> {
  final TextEditingController _usernameController = TextEditingController();
  bool _isLoading = false;
  bool hasRequestedUsers = false;
  String? _searchError;

  List<Contact> _openRequestsContacts = [];
  int _declinedRequests = 0;
  late StreamSubscription<List<Contact>> _contactsStream;

  AnnouncedUsersWithRelations _newAnnouncedUsers = {};
  late StreamSubscription<AnnouncedUsersWithRelations> _newAnnouncedUsersStream;

  AnnouncedUsersWithRelations _allAnnouncedUsers = {};
  late StreamSubscription<AnnouncedUsersWithRelations> _allAnnouncedUsersStream;

  @override
  void initState() {
    super.initState();
    // Contact requests belong to no conversation, so this list is the only
    // place they can be acknowledged and taken off the app badge.
    unawaited(NativeNotificationService.clearContactRequests());
    unawaitedRustCall(
      RustApi.refreshBannedRequests(),
      'refreshBannedRequests',
    );
    _contactsStream =
        watchRustDatabase(
          (control) => rust_contacts.watchContacts(
            input: db_contacts.ContactQuery(
              filter: db_contacts.ContactFilter.notAccepted,
              ids: Int64List(0),
            ),
            control: control,
          ),
        ).listen(
          (update) {
            if (mounted) {
              setState(() {
                _openRequestsContacts = update;
              });
              unawaited(_countDeclinedRequests());
            }
          },
        );

    _newAnnouncedUsersStream =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_user_discovery
                .watchDiscoverySuggestions(
                  onlyNew: true,
                  threshold: userService.currentUser.userDiscoveryThreshold,
                  control: control,
                )
                .map(announcedUsersWithRelations),
          ),
          userService.onUserUpdated,
        ).listen((update) {
          if (mounted) {
            setState(() {
              _newAnnouncedUsers = update;
            });
          }
        });
    _allAnnouncedUsersStream =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_user_discovery
                .watchDiscoverySuggestions(
                  onlyNew: false,
                  threshold: userService.currentUser.userDiscoveryThreshold,
                  control: control,
                )
                .map(announcedUsersWithRelations),
          ),
          userService.onUserUpdated,
        ).listen((update) {
          if (mounted) {
            setState(() {
              _allAnnouncedUsers = update;
            });
          }
        });

    if (widget.username != null) {
      _usernameController.text = widget.username!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _requestNewUserByUsername(widget.username!);
      });
    }
    rust_user_discovery.markDiscoveryAnnouncementsShown(
      transaction: currentDatabaseSession(),
    );
  }

  /// Declining changes the contact as well, so this runs whenever the list of
  /// open requests does.
  Future<void> _countDeclinedRequests() async {
    try {
      final count = await RustApi.countDeclinedContactRequests();
      if (mounted) setState(() => _declinedRequests = count);
    } catch (error) {
      Log.warn('Could not count the declined contact requests: $error');
    }
  }

  Future<void> _shareProfile() async {
    final pubKey = await RustSignal.getUserPublicKey();
    final params = ShareParams(
      text:
          'https://me.twonly.eu/${userService.currentUser.username}#${base64Url.encode(pubKey)}',
    );
    await SharePlus.instance.share(params);
  }

  @override
  void dispose() {
    _contactsStream.cancel();
    _newAnnouncedUsersStream.cancel();
    _allAnnouncedUsersStream.cancel();
    super.dispose();
  }

  void _setSearchError(String? error) {
    if (!mounted) return;
    setState(() {
      _searchError = error;
    });
  }

  Future<void> _requestNewUserByUsername(String input) async {
    final username = input.trim().toLowerCase();
    if (username.isEmpty || _isLoading) return;
    FocusScope.of(context).unfocus();

    if (userService.currentUser.username == username) {
      _setSearchError(context.lang.searchUsernameIsSelf);
      return;
    }

    setState(() {
      _isLoading = true;
      _searchError = null;
    });

    FrbUserData? userdata;
    var tooManySearches = false;
    try {
      userdata = await RustApi.getUserData(
        username: username,
        // Finds the owner of the link even if they turned off being found by
        // their username.
        publicIdentityKey: username == widget.username?.toLowerCase()
            ? widget.publicKey
            : null,
      );
    } catch (error) {
      userdata = null;
      tooManySearches =
          apiErrorCodeOf(error) == ErrorCode.TooManyRequests.value;
    }

    Contact? existing;
    if (userdata != null) {
      existing = await rust_contacts.getContact(
        id: userdata.userId,
        transaction: currentDatabaseSession(),
      );
    }
    if (!mounted) return;

    setState(() {
      _isLoading = false;
    });

    if (userdata == null) {
      _setSearchError(
        tooManySearches
            ? context.lang.searchUsernameTooMany
            : context.lang.searchUsernameNotFound,
      );
      return;
    }

    if (existing != null && !existing.deletedByUser && !existing.blocked) {
      if (existing.accepted) {
        _setSearchError(context.lang.searchUsernameAlreadyFriend(username));
        // Opening a friend's profile link is still a way to verify them.
        await _maybeMarkVerifiedFromLink(username, userdata.userId);
        return;
      }
      if (existing.requested) {
        _setSearchError(context.lang.searchUsernameRequestedYou(username));
        return;
      }
      // A contact row without `requestedByUser` is left over from a request
      // that could not be sent, so the user may try again.
      if (existing.requestedByUser != 0) {
        _setSearchError(
          context.lang.searchUsernameAlreadyRequested(username),
        );
        return;
      }
    }

    final joinedAt = userdata.joinedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            userdata.joinedAt! * Duration.millisecondsPerSecond,
            isUtc: true,
          );

    final addUser = await AddContactSheet.show(
      context,
      username,
      joinedAt: joinedAt,
    );

    if (addUser != true || !mounted) return;

    await rust_contacts.upsertContact(
      patch: ContactPatch(
        username: username,
        userId: userdata.userId,
        requested: false,
        blocked: false,
        deletedByUser: false,
        joinedAt: joinedAt == null
            ? null
            : NullableInt(value: databaseNullableSeconds(joinedAt)),
      ),
      transaction: currentDatabaseSession(),
    );

    // Only a request that was actually sent marks the contact as requested
    // and lists it under the open requests.
    final sent = await RustApi.tryRequestContactById(
      contactId: userdata.userId,
      expectedPublicKey: userdata.publicIdentityKey,
    );

    if (!mounted) return;
    if (!sent) {
      showSnackbar(context, context.lang.additionalUserAddError(username));
      return;
    }

    // Only now is there a session whose key the link can confirm.
    await _maybeMarkVerifiedFromLink(username, userdata.userId);
    if (!mounted) return;

    _usernameController.clear();
    setState(() {});
    showSnackbar(
      context,
      context.lang.requestedUserToastText(username),
      level: SnackbarLevel.success,
    );
  }

  /// When the page was opened from a profile link whose public key is the one
  /// our session with the contact uses, offer to mark them as verified.
  Future<void> _maybeMarkVerifiedFromLink(
    String username,
    int contactId,
  ) async {
    final publicKey = widget.publicKey;
    if (publicKey == null ||
        !await KeyVerificationService.isSessionKey(contactId, publicKey) ||
        !mounted) {
      return;
    }
    final markAsVerified = await LinkTrustDialog.show(
      context,
      title: context.lang.linkFromUsername(username),
      message: context.lang.linkFromUsernameLong,
    );
    if (markAsVerified) {
      await rust_key_verifications.changeKeyVerification(
        contact: contactId,
        kind: VerificationType.link.name,
        updateDiscovery: userService.currentUser.isUserDiscoveryEnabled,
        verifiedAt: clock.now().millisecondsSinceEpoch,
        callbackId: isolateCallbackId,
        transaction: currentDatabaseSession(),
      );
    }
  }

  Widget _buildSearchSuffix(BuildContext context) {
    if (_usernameController.text.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          style: IconButton.styleFrom(
            foregroundColor: context.color.onSurfaceVariant,
            minimumSize: const Size(32, 32),
            padding: EdgeInsets.zero,
          ),
          iconSize: 18,
          icon: const MyIcon(MyIcons.closeRounded),
          onPressed: () {
            _usernameController.clear();
            setState(() {
              _searchError = null;
            });
          },
        ),
        Padding(
          padding: const EdgeInsets.only(right: 6, left: 2),
          child: SizedBox(
            width: 36,
            height: 36,
            child: _isLoading
                ? Padding(
                    padding: const EdgeInsets.all(8),
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        context.color.primary,
                      ),
                    ),
                  )
                : IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: context.color.primary,
                      foregroundColor: context.color.onPrimary,
                      padding: EdgeInsets.zero,
                      shape: const CircleBorder(),
                    ),
                    iconSize: 20,
                    icon: const MyIcon(MyIcons.arrowForwardRounded),
                    onPressed: () => _requestNewUserByUsername(
                      _usernameController.text,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEmpty = _openRequestsContacts.isEmpty && _newAnnouncedUsers.isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.addFriendTitle),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          children: [
            MyInput(
              controller: _usernameController,
              hintText: context.lang.searchUsernameInput,
              prefixIcon: const MyIcon(MyIcons.search, size: 20),
              errorText: _searchError,
              onChanged: (value) {
                _usernameController.text = value.toLowerCase();
                _usernameController.selection = TextSelection.fromPosition(
                  TextPosition(offset: _usernameController.text.length),
                );
                setState(() {
                  _searchError = null;
                });
              },
              onSubmitted: _requestNewUserByUsername,
              suffixIcon: _buildSearchSuffix(context),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _AddFriendActionTile(
                    icon: MyIcons.shareOutlined,
                    label: context.lang.addFriendActionShare,
                    highlighted: true,
                    onTap: _shareProfile,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _AddFriendActionTile(
                    icon: MyIcons.qrCodeScannerRounded,
                    label: context.lang.addFriendActionMyQr,
                    onTap: () => ProfileQrCodeComp.showSheet(context),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _AddFriendActionTile(
                    icon: MyIcons.camera,
                    label: context.lang.addFriendActionScan,
                    onTap: () => context.push(Routes.cameraQRScanner),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            UnwantedRequestsHintComp(
              openRequests: _openRequestsContacts
                  .where((c) => c.requested)
                  .length,
              declinedRequests: _declinedRequests,
            ),
            OpenRequestsListComp(
              contacts: _openRequestsContacts,
              relations: _allAnnouncedUsers,
            ),
            FriendSuggestionsComp(_newAnnouncedUsers),
            if (isEmpty) const _AddFriendEmptyState(),
          ],
        ),
      ),
    );
  }
}

class _AddFriendActionTile extends StatelessWidget {
  const _AddFriendActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final MyIcons icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final background = highlighted
        ? colors.primary.withValues(alpha: 0.14)
        : colors.surfaceContainerLow;
    final iconBackground = highlighted
        ? colors.primary
        : colors.surfaceContainerHighest;
    final iconColor = highlighted ? colors.onPrimary : colors.onSurface;

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconBackground,
                  shape: BoxShape.circle,
                ),
                child: MyIcon(icon, size: 17, color: iconColor),
              ),
              const SizedBox(height: 10),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddFriendEmptyState extends StatelessWidget {
  const _AddFriendEmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              shape: BoxShape.circle,
            ),
            child: MyIcon(
              MyIcons.groupOutlined,
              size: 26,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            context.lang.addFriendEmptyTitle,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.lang.addFriendEmptyBody,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

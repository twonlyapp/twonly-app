import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/user_discovery.dart'
    as rust_user_discovery;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/core/database/app/user_discovery/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/request_card.comp.dart';
import 'package:twonly/src/visual/views/groups/group.view.dart';

List<TextSpan> buildFriendsListText(
  BuildContext context,
  List<(Contact, DateTime?)> friends,
) {
  final names = friends.map((f) => getContactDisplayName(f.$1)).toList();
  return buildFriendsListTextString(context, names);
}

List<TextSpan> buildFriendsListTextString(
  BuildContext context,
  List<String> friends,
) {
  final names = friends.map((f) => '*$f*').toList();

  return formattedText(
    context,
    context.lang.friendSuggestionsFriendsWith(
      joinWithAnd(names, context.lang.andWord),
    ),
  );
}

class FriendSuggestionsComp extends StatelessWidget {
  const FriendSuggestionsComp(this.announcedUsers, {super.key});

  final AnnouncedUsersWithRelations announcedUsers;

  Future<void> _requestAnnouncedUser(
    BuildContext context,
    UserDiscoveryAnnouncedUser user,
  ) async {
    Log.info('Requesting user via friend suggestions');

    FrbUserData? userdata;
    try {
      userdata = await RustApi.getUserById(
        userId: user.announcedUserId,
      );
    } catch (_) {
      userdata = null;
    }

    if (userdata == null) {
      if (context.mounted) {
        showNetworkIssue(context);
      }
      return;
    }

    final added = await rust_contacts.upsertContact(
      patch: ContactPatch(
        username: user.username,
        userId: userdata.userId,
        requested: false,
        blocked: false,
        deletedByUser: false,
        joinedAt: userdata.joinedAt == null
            ? null
            : NullableInt(
                value: databaseNullableSeconds(
                  DateTime.fromMillisecondsSinceEpoch(
                    userdata.joinedAt! * Duration.millisecondsPerSecond,
                    isUtc: true,
                  ),
                ),
              ),
      ),
      transaction: currentDatabaseSession(),
    );

    if (added > 0) {
      await RustApi.tryRequestContactById(
        contactId: userdata.userId,
        expectedPublicKey: userdata.publicIdentityKey,
      );
    }
  }

  Future<void> _hideAnnouncedUser(int userId) async {
    await rust_user_discovery.updateDiscoveryAnnouncement(
      id: userId,
      patch: const UserDiscoveryAnnouncedUserPatch(isHidden: true),
      transaction: currentDatabaseSession(),
    );
  }

  Future<void> _askFriends(
    BuildContext context,
    UserDiscoveryAnnouncedUser user,
    List<(Contact, DateTime?)> friends,
  ) async {
    Log.info('Asking friends about user: ${user.announcedUserId}');
    final selectedFriends = <int>{};
    final username = user.username ?? '';

    final result = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text(context.lang.askFriendsDialogTitle(username)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.lang.askFriendsDialogDescription),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: friends.map((f) {
                          final contact = f.$1;
                          final isSelected = selectedFriends.contains(
                            contact.userId,
                          );
                          return CheckboxListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              contact.displayName ?? contact.username,
                            ),
                            value: isSelected,
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  selectedFriends.add(contact.userId);
                                } else {
                                  selectedFriends.remove(contact.userId);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(context.lang.askFriendsDialogCancel),
                ),
                TextButton(
                  onPressed: selectedFriends.isEmpty
                      ? null
                      : () => Navigator.pop(context, true),
                  child: Text(context.lang.askFriendsDialogConfirm),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == true && selectedFriends.isNotEmpty) {
      for (final contactId in selectedFriends) {
        await RustApi.insertAndSendAskAboutUser(
          contactId: contactId,
          askAboutUserId: user.announcedUserId,
        );
      }

      await rust_user_discovery.updateDiscoveryAnnouncement(
        id: user.announcedUserId,
        patch: const UserDiscoveryAnnouncedUserPatch(wasAskedFriends: true),
        transaction: currentDatabaseSession(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (announcedUsers.isEmpty) return const SizedBox.shrink();
    final subtitleStyle = TextStyle(
      fontSize: 12,
      height: 1.3,
      color: context.color.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RequestSectionHeader(context.lang.friendSuggestionsTitle),
        ...announcedUsers.entries.map((announcedUser) {
          final user = announcedUser.key;
          final friends = announcedUser.value;
          final friendsList = buildFriendsListText(context, friends);

          return RequestCard(
            key: ValueKey(user.announcedUserId),
            avatar: const AvatarIcon(fontSize: 22),
            title: Text(user.username!),
            subtitle: StreamBuilder<List<Group>>(
              stream: watchRustDatabase(
                (control) => rust_groups.watchGroups(
                  input: db_groups.GroupQuery(
                    filter: db_groups.GroupFilter.nonDirectForContact,
                    contactId: user.announcedUserId,
                  ),
                  control: control,
                ),
              ),
              builder: (context, snapshot) {
                var text = friendsList;
                if (snapshot.hasData && snapshot.data!.isNotEmpty) {
                  text += formattedText(
                    context,
                    context.lang.friendSuggestionsGroupMemberIn(
                      joinWithAnd(
                        snapshot.data!.map((g) => '*${g.groupName}*').toList(),
                        context.lang.andWord,
                      ),
                    ),
                  );
                }
                return RichText(
                  text: TextSpan(children: text, style: subtitleStyle),
                );
              },
            ),
            onDismiss: () => _hideAnnouncedUser(user.announcedUserId),
            dismissTooltip: context.lang.friendSuggestionsHide,
            actions: [
              Expanded(
                child: RequestCardButton(
                  primary: true,
                  icon: const FaIcon(FontAwesomeIcons.userPlus, size: 14),
                  label: context.lang.friendSuggestionsRequest,
                  onPressed: () => _requestAnnouncedUser(context, user),
                ),
              ),
              if (!user.wasAskedFriends)
                Expanded(
                  child: RequestCardButton(
                    icon: const FaIcon(
                      FontAwesomeIcons.circleQuestion,
                      size: 14,
                    ),
                    label: context.lang.friendSuggestionsAskFriend,
                    onPressed: () => _askFriends(context, user, friends),
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }
}

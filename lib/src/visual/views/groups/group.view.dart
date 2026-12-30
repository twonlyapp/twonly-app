import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/group_enums.dart';
import 'package:twonly/src/services/webxdc/webxdc.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/contact_groups.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/components/muted_icon.comp.dart';
import 'package:twonly/src/visual/components/select_chat_deletion_time.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/text_input_sheet.comp.dart';
import 'package:twonly/src/visual/components/verification_badge.comp.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/pro_badge.element.dart';
import 'package:twonly/src/visual/views/chats/chat_design.view.dart';
import 'package:twonly/src/visual/views/contact/contact.view.dart';
import 'package:twonly/src/visual/views/contact/contact_components/restore_flame.comp.dart';
import 'package:twonly/src/visual/views/contact/select_contact_groups.view.dart';
import 'package:twonly/src/visual/views/groups/group_create_select_members.view.dart';
import 'package:twonly/src/visual/views/groups/group_member.context.dart';
import 'package:twonly/src/visual/views/settings/profile/profile.view.dart';
import 'package:twonly/src/visual/views/webxdc/webxdc_chat_apps.view.dart';

class GroupView extends StatefulWidget {
  const GroupView(this.groupId, {super.key});

  final String groupId;

  @override
  State<GroupView> createState() => _GroupViewState();
}

class _GroupViewState extends State<GroupView> {
  Group? _group;

  /// Whether one-time apps were placed into this group. The tile leading to
  /// them is left out otherwise, and the view waits for the answer so the
  /// list does not shift when it arrives.
  bool? _hasChatApps;

  /// Whether a key that belongs to none of the visible admins can change the
  /// group.
  bool _hasUnknownAdminKeys = false;

  List<(Contact, GroupMember)> members = [];

  late StreamSubscription<Group?> groupSub;
  late StreamSubscription<List<(Contact, GroupMember)>> membersSub;

  @override
  void initState() {
    super.initState();
    initAsync();
  }

  @override
  void dispose() {
    groupSub.cancel();
    membersSub.cancel();
    super.dispose();
  }

  Future<void> initAsync() async {
    // Opening the group is the user's way of retrying: ask for every member
    // key that is still missing, ignoring the per-member request interval.
    // Without a member's key the admin actions on them stay hidden.
    unawaited(
      rust_groups.fetchMissingGroupPublicKeys(
        groupId: widget.groupId,
        force: true,
      ),
    );

    unawaited(
      WebxdcService.oneTimeInstances(widget.groupId, const []).then((apps) {
        if (mounted) setState(() => _hasChatApps = apps.isNotEmpty);
      }),
    );

    final groupStream = watchRustDatabase(
      (control) => rust_groups.watchGroups(
        input: db_groups.GroupQuery(
          filter: db_groups.GroupFilter.id,
          groupId: widget.groupId,
        ),
        control: control,
      ),
    ).map((rows) => rows.isEmpty ? null : rows.single);
    groupSub = groupStream.listen((update) {
      if (update != null) {
        setState(() {
          _group = update;
        });
        // The count lies in the watched row, so every change of it leads here.
        unawaited(_loadUnknownAdminKeys());
      }
    });
    final membersStream = watchRustDatabase(
      (control) => rust_groups
          .watchGroupContacts(
            input: db_groups.GroupMembersQuery(
              groupId: widget.groupId,
            ),
            control: control,
          )
          .map(joinedGroupContacts),
    );
    membersSub = membersStream.listen((update) {
      setState(() {
        members = update;
        members.sort(
          (b, a) => (a.$2.memberState ?? MemberState.normal).index.compareTo(
            (b.$2.memberState ?? MemberState.normal).index,
          ),
        );
      });
    });
  }

  Future<void> _loadUnknownAdminKeys() async {
    final count = await rust_groups.unknownAdminKeys(groupId: widget.groupId);
    if (mounted) setState(() => _hasUnknownAdminKeys = count > 0);
  }

  Future<void> _showUnknownAdminKeys() async {
    final lang = context.lang;
    if (!_group!.isGroupAdmin) {
      await showAlertDialog(
        context,
        lang.groupUnknownAdminKeyTitle,
        '${lang.groupUnknownAdminKeyBody}\n\n${lang.groupUnknownAdminKeyAskAdmin}',
        customCancel: '',
      );
      return;
    }
    final ok = await showAlertDialog(
      context,
      lang.groupUnknownAdminKeyTitle,
      '${lang.groupUnknownAdminKeyBody}\n\n${lang.groupUnknownAdminKeyRemoveQuestion}',
      customOk: lang.groupUnknownAdminKeyRemoveBtn,
    );
    if (!ok) return;
    try {
      final removed = await rust_groups.removeUnknownAdminKeys(
        groupId: widget.groupId,
      );
      if (!removed && mounted) {
        showSnackbar(context, lang.groupUnknownAdminKeyKeyMissing);
      }
    } catch (error) {
      Log.warn('Could not remove unknown admin keys: $error');
      if (mounted) showNetworkIssue(context);
    }
    await _loadUnknownAdminKeys();
  }

  Future<void> _setNotificationsMuted(bool muted) async {
    await rust_groups.updateGroup(
      id: widget.groupId,
      patch: GroupPatch(notificationsMuted: muted),
      transaction: currentDatabaseSession(),
    );
  }

  Future<void> _updateGroupName() async {
    final newGroupName = await showGroupNameChangeDialog(context, _group!);

    if (context.mounted &&
        newGroupName != null &&
        newGroupName != '' &&
        newGroupName != _group!.groupName) {
      if (!await rust_groups.updateGroupName(
        groupId: _group!.groupId,
        groupName: newGroupName,
      )) {
        if (mounted) {
          showNetworkIssue(context);
        }
      }
    }
  }

  Future<void> _addNewGroupMembers() async {
    final selectedUserIds =
        await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => GroupCreateSelectMembersView(
                  groupId: _group?.groupId,
                ),
              ),
            )
            as List<int>?;
    if (selectedUserIds == null) return;
    if (!await rust_groups.addNewGroupMembers(
      groupId: _group!.groupId,
      memberIds: Int64List.fromList(selectedUserIds),
    )) {
      if (mounted) {
        showNetworkIssue(context);
      }
    }
  }

  Future<void> _leaveGroup() async {
    final ok = await showAlertDialog(
      context,
      context.lang.leaveGroupSureTitle,
      context.lang.leaveGroupSureBody,
      customOk: context.lang.leaveGroupSureOkBtn,
    );
    if (!ok) return;

    // 1. Check if I am the only admin, while there are still normal members
    // -> ERROR first select new admin

    if (members.isNotEmpty) {
      // In case there are other members, check that there is at least one other admin before I leave the group.

      if (_group!.isGroupAdmin) {
        if (!members.any((m) => m.$2.memberState == MemberState.admin)) {
          if (!mounted) return;
          await showAlertDialog(
            context,
            context.lang.leaveGroupSelectOtherAdminTitle,
            context.lang.leaveGroupSelectOtherAdminBody,
            customCancel: '',
          );
          return;
        }
      }
    }

    final success = await rust_groups.leaveGroup(groupId: _group!.groupId);

    if (!success) {
      if (mounted) {
        showNetworkIssue(context);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_group == null || _hasChatApps == null) {
      return Container();
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text(''),
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: AvatarIcon(
              group: _group,
              fontSize: 30,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                substringBy(_group!.groupName, 25),
                style: const TextStyle(fontSize: 20),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8, left: 1),
                child: VerificationBadgeComp(
                  key: Key(_group!.groupId),
                  group: _group,
                ),
              ),
              if (_group!.notificationsMuted)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: MutedIcon(),
                ),
              FlameCounterWidget(
                groupId: _group?.groupId,
              ),
            ],
          ),
          const SizedBox(height: 50),
          if (_hasUnknownAdminKeys && !_group!.leftGroup)
            BetterListTile(
              icon: MyIcons.warningAmberRounded,
              color: context.color.error,
              text: context.lang.groupUnknownAdminKeyTitle,
              subtitle: Text(context.lang.groupUnknownAdminKeySubtitle),
              onTap: _showUnknownAdminKeys,
            ),
          if (_group!.isGroupAdmin && !_group!.leftGroup)
            BetterListTile(
              icon: MyIcons.editOutlined,
              text: context.lang.groupNameInput,
              onTap: _updateGroupName,
            ),
          BetterListTile(
            icon: _group!.notificationsMuted
                ? MyIcons.notificationsOffOutlined
                : MyIcons.notifications,
            text: context.lang.contactMuteNotifications,
            trailing: Switch.adaptive(
              value: _group!.notificationsMuted,
              onChanged: _setNotificationsMuted,
            ),
            onTap: () => _setNotificationsMuted(!_group!.notificationsMuted),
          ),
          SelectChatDeletionTimeListTitle(
            groupId: widget.groupId,
            disabled: !_group!.isGroupAdmin,
          ),
          BetterListTile(
            icon: MyIcons.paletteOutlined,
            text: context.lang.chatDesignTitle,
            trailing: const ProBadge(),
            onTap: () => context.navPush(ChatDesignView(group: _group!)),
          ),
          if (_hasChatApps!)
            BetterListTile(
              icon: MyIcons.layers,
              text: context.lang.webxdcChatApps,
              onTap: () => context.navPush(
                WebxdcChatAppsView(groupId: widget.groupId),
              ),
            ),
          ContactGroupsSubtitleBuilder(
            groupId: widget.groupId,
            builder: (context, subtitleWidget) {
              return BetterListTile(
                icon: MyIcons.tag,
                text: context.lang.contactGroupsTitle,
                subtitle: subtitleWidget,
                onTap: () {
                  context.navPush(
                    SelectContactGroupsView(groupId: widget.groupId),
                  );
                },
              );
            },
          ),
          const Divider(),
          if (!_group!.leftGroup) RestoreFlameComp(groupId: widget.groupId),
          ListTile(
            title: Padding(
              padding: const EdgeInsets.only(left: 17),
              child: Text(
                '${members.length + 1} ${context.lang.groupMembers}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          if (_group!.isGroupAdmin && !_group!.leftGroup)
            BetterListTile(
              icon: MyIcons.add,
              text: context.lang.addMember,
              onTap: _addNewGroupMembers,
            ),
          BetterListTile(
            padding: const EdgeInsets.only(left: 13),
            leading: const AvatarIcon(
              myAvatar: true,
              fontSize: 16,
            ),
            text: context.lang.you,
            trailing: (_group!.isGroupAdmin) ? Text(context.lang.admin) : null,
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const ProfileView(),
                ),
              );
            },
          ),
          ...members.map((member) {
            return GroupMemberContextMenu(
              key: ValueKey(member.$1.userId),
              group: _group!,
              contact: member.$1,
              member: member.$2,
              child: ContactGroupsSubtitleBuilder(
                userId: member.$1.userId,
                builder: (context, subtitleWidget) {
                  return BetterListTile(
                    padding: const EdgeInsets.only(left: 13),
                    leading: AvatarIcon(
                      contactId: member.$1.userId,
                      fontSize: 16,
                    ),
                    textWidget: Row(
                      children: [
                        Text(getContactDisplayName(member.$1, maxLength: 25)),
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: VerificationBadgeComp(
                            key: Key(member.$2.contactId.toString()),
                            contact: member.$1,
                          ),
                        ),
                      ],
                    ),
                    subtitle: subtitleWidget,
                    trailing: (member.$2.memberState == MemberState.admin)
                        ? Text(context.lang.admin)
                        : null,
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => ContactView(member.$1.userId),
                        ),
                      );
                    },
                  );
                },
              ),
            );
          }),
          const SizedBox(height: 10),
          const Divider(),
          const SizedBox(height: 10),
          if (!_group!.leftGroup)
            BetterListTile(
              icon: MyIcons.logOut,
              color: context.color.error,
              text: context.lang.leaveGroup,
              onTap: _leaveGroup,
            )
          else
            ListTile(
              title: Padding(
                padding: const EdgeInsets.only(left: 17),
                child: Text(
                  context.lang.groupYouAreNowLongerAMember,
                  style: const TextStyle(
                    fontSize: 14,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<String?> showGroupNameChangeDialog(
  BuildContext context,
  Group group,
) {
  return showTextInputSheet(
    context,
    leading: AvatarIcon(group: group, fontSize: 32),
    title: context.lang.groupNameInput,
    confirmLabel: context.lang.save,
    initialText: group.groupName,
    hintText: context.lang.groupNameInput,
    textCapitalization: TextCapitalization.words,
  );
}

void showNetworkIssue(BuildContext context) {
  showSnackbar(
    context,
    context.lang.groupNetworkIssue,
  );
}

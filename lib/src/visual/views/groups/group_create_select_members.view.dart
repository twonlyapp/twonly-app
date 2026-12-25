import 'dart:async';
import 'dart:collection';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/contact_groups.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/components/select_all_contacts_button.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/verification_badge.comp.dart';
import 'package:twonly/src/visual/context_menu/user.context_menu.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';
import 'package:twonly/src/visual/views/groups/group_create_select_group_name.view.dart';

class GroupCreateSelectMembersView extends StatefulWidget {
  const GroupCreateSelectMembersView({this.groupId, super.key});
  final String? groupId;
  @override
  State<GroupCreateSelectMembersView> createState() => _StartNewChatView();
}

class _StartNewChatView extends State<GroupCreateSelectMembersView> {
  List<Contact> contacts = [];
  List<Contact> allContacts = [];
  final TextEditingController searchUserName = TextEditingController();
  late StreamSubscription<List<Contact>> contactSub;

  final HashSet<int> selectedUsers = HashSet();
  final HashSet<int> alreadyInGroup = HashSet();

  @override
  void initState() {
    super.initState();

    final stream = watchRustDatabase(
      (control) => rust_contacts.watchContacts(
        input: db_contacts.ContactQuery(
          filter: db_contacts.ContactFilter.accepted,
          ids: Int64List(0),
        ),
        control: control,
      ),
    );

    contactSub = stream.listen((update) async {
      update.sort(
        (a, b) => getContactDisplayName(a).compareTo(getContactDisplayName(b)),
      );
      setState(() {
        allContacts = update;
      });
      await filterUsers();
    });
    initAsync();
  }

  Future<void> initAsync() async {
    if (widget.groupId != null) {
      final members = joinedGroupContacts(
        await rust_groups.getGroupContacts(
          input: db_groups.GroupMembersQuery(
            groupId: widget.groupId,
            orderForChats: true,
          ),
          transaction: currentDatabaseSession(),
        ),
      ).map((row) => row.$1).toList(growable: false);
      for (final member in members) {
        alreadyInGroup.add(member.userId);
      }
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    unawaited(contactSub.cancel());
    super.dispose();
  }

  Future<void> filterUsers() async {
    if (searchUserName.value.text.isEmpty) {
      setState(() {
        contacts = allContacts;
      });
      return;
    }
    final usersFiltered = allContacts
        .where(
          (user) => getContactDisplayName(
            user,
          ).toLowerCase().contains(searchUserName.value.text.toLowerCase()),
        )
        .toList();
    setState(() {
      contacts = usersFiltered;
    });
  }

  void toggleSelectedUser(int userId) {
    if (alreadyInGroup.contains(userId)) return;
    if (!selectedUsers.contains(userId)) {
      if (selectedUsers.length + alreadyInGroup.length > 256) {
        showSnackbar(context, context.lang.groupSizeLimitError(256));
        return;
      }
      selectedUsers.add(userId);
    } else {
      selectedUsers.remove(userId);
    }
    setState(() {});
  }

  /// Selects every listed contact, or clears them once all are selected.
  void _toggleAll(List<int> userIds, {required bool allSelected}) {
    if (allSelected) {
      setState(() => selectedUsers.removeAll(userIds));
      return;
    }
    final total = {...selectedUsers, ...userIds}.length + alreadyInGroup.length;
    if (total > 256) {
      showSnackbar(context, context.lang.groupSizeLimitError(256));
      return;
    }
    setState(() => selectedUsers.addAll(userIds));
  }

  Future<void> submitChanges() async {
    if (widget.groupId != null) {
      Navigator.pop(context, selectedUsers.toList());
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => GroupCreateSelectGroupNameView(
          selectedUsers: allContacts
              .where((t) => selectedUsers.contains(t.userId))
              .toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectable = [
      for (final user in contacts)
        if (!alreadyInGroup.contains(user.userId)) user.userId,
    ];
    final allSelected =
        selectable.isNotEmpty && selectable.every(selectedUsers.contains);
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.groupId == null
                ? context.lang.selectMembers
                : context.lang.addMember,
          ),
          actions: [
            if (selectable.isNotEmpty)
              SelectAllContactsButton(
                allSelected: allSelected,
                onPressed: () =>
                    _toggleAll(selectable, allSelected: allSelected),
              ),
          ],
        ),
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        floatingActionButton: MyButton(
          variant: MyButtonVariant.primaryMiddle,
          onPressed: selectedUsers.isEmpty ? null : submitChanges,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MyIcon(MyIcons.editSquare, size: 16),
              const SizedBox(width: 8),
              Text(
                widget.groupId == null
                    ? context.lang.next
                    : context.lang.updateGroup,
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(
              bottom: 40,
              left: 10,
              top: 20,
              right: 10,
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: MyInput(
                    controller: searchUserName,
                    dense: true,
                    fontWeight: FontWeight.normal,
                    hintText: context.lang.shareImageSearchAllContacts,
                    prefixIcon: const MyIcon(MyIcons.search, size: 20),
                    onChanged: (_) => unawaited(filterUsers()),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    restorationId: 'new_message_users_list',
                    // The checkboxes show who is selected; no list of chips
                    // above repeats it.
                    itemCount: contacts.length,
                    itemBuilder: (context, i) {
                      final user = contacts[i];
                      return UserContextMenu(
                        key: ValueKey(user.userId),
                        contact: user,
                        child: ContactGroupsSubtitleBuilder(
                          userId: user.userId,
                          additionalSubtitle:
                              alreadyInGroup.contains(user.userId)
                              ? Text(context.lang.alreadyInGroup)
                              : null,
                          builder: (context, subtitleWidget) {
                            return ListTile(
                              title: Row(
                                children: [
                                  Text(getContactDisplayName(user)),
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      right: 8,
                                      left: 1,
                                    ),
                                    child: VerificationBadgeComp(
                                      contact: user,
                                    ),
                                  ),
                                  FlameCounterWidget(
                                    contactId: user.userId,
                                    prefix: true,
                                  ),
                                ],
                              ),
                              subtitle: subtitleWidget,
                              leading: AvatarIcon(
                                contactId: user.userId,
                                fontSize: 13,
                              ),
                              trailing: Checkbox.adaptive(
                                value:
                                    selectedUsers.contains(user.userId) |
                                    alreadyInGroup.contains(user.userId),
                                side: WidgetStateBorderSide.resolveWith(
                                  (states) {
                                    if (states.contains(WidgetState.selected)) {
                                      return const BorderSide(width: 0);
                                    }
                                    return BorderSide(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.outline,
                                    );
                                  },
                                ),
                                onChanged: (value) {
                                  toggleSelectedUser(user.userId);
                                },
                              ),
                              onTap: () {
                                toggleSelectedUser(user.userId);
                              },
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

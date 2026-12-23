import 'dart:async';
import 'dart:collection';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contact_groups.dart'
    as rust_contact_groups;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contact_groups/table.dart'
    as db_contact_groups;
import 'package:twonly/core/database/app/contact_groups/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_chip.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/share_image_contact_selection_components/first_seen_order.dart';
import 'package:twonly/src/visual/views/contact/contact_group_settings.view.dart';

class ContactGroupShortcutRow extends StatefulWidget {
  const ContactGroupShortcutRow({
    required this.selectedGroupIds,
    required this.updateSelectedGroupIds,
    super.key,
  });

  final HashSet<String> selectedGroupIds;
  final void Function(String, bool) updateSelectedGroupIds;

  @override
  State<ContactGroupShortcutRow> createState() =>
      _ContactGroupShortcutRowState();
}

class _ContactGroupShortcutRowState extends State<ContactGroupShortcutRow> {
  List<ContactGroup> _contactGroups = [];
  final List<int> _order = [];

  /// The chats each shortcut selects, by contact group.
  Map<int, Set<String>> _targets = {};
  int _targetsGeneration = 0;
  late final StreamSubscription<List<ContactGroup>> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription =
        watchRustDatabase(
          (control) => rust_contact_groups.watchContactGroups(
            filter: db_contact_groups.ContactGroupFilter.shortcuts,
            control: control,
          ),
        ).listen((
          contactGroups,
        ) {
          if (!mounted) return;
          setState(
            () => _contactGroups = inFirstSeenOrder(contactGroups, _order),
          );
          unawaited(_loadTargets());
        });
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  Future<void> _loadTargets() async {
    final generation = ++_targetsGeneration;
    final contactGroups = _contactGroups;
    // The direct chats are looked up once for every shortcut, instead of
    // one query after the other for each of their members.
    final directChats = await _directChats();
    final resolved = await Future.wait(
      contactGroups.map(
        (contactGroup) => _resolveTargets(contactGroup, directChats),
      ),
    );
    if (!mounted || generation != _targetsGeneration) return;
    setState(
      () => _targets = {
        for (var i = 0; i < contactGroups.length; i++)
          contactGroups[i].id: resolved[i],
      },
    );
  }

  /// The direct chat of each contact, from two queries for all of them.
  Future<Map<int, String>> _directChats() async {
    final session = currentDatabaseSession();
    final (directGroups, members) = await (
      rust_groups.listGroups(
        input: const db_groups.GroupQuery(
          filter: db_groups.GroupFilter.direct,
        ),
        transaction: session,
      ),
      rust_groups.listGroupMembers(
        input: const db_groups.GroupMembersQuery(activeOnly: false),
        transaction: session,
      ),
    ).wait;
    final directGroupIds = {for (final group in directGroups) group.groupId};
    final directChats = <int, String>{};
    for (final member in members) {
      if (directGroupIds.contains(member.groupId)) {
        directChats.putIfAbsent(member.contactId, () => member.groupId);
      }
    }
    return directChats;
  }

  Future<Set<String>> _resolveTargets(
    ContactGroup contactGroup, [
    Map<int, String>? directChats,
  ]) async {
    final members = await rust_contact_groups.getContactGroupMembers(
      id: contactGroup.id,
      transaction: currentDatabaseSession(),
    );
    final chats = directChats ?? await _directChats();
    return {
      for (final member in members)
        if (member.groupId != null)
          member.groupId!
        else if (member.userId != null && chats[member.userId] != null)
          chats[member.userId]!,
    };
  }

  /// A shortcut is on while every chat it stands for is selected, however
  /// they came to be.
  bool _isSelected(Set<String>? targets) =>
      targets != null &&
      targets.isNotEmpty &&
      widget.selectedGroupIds.containsAll(targets);

  Future<void> _openSettings([ContactGroup? contactGroup]) async {
    await context.navPush(
      ContactGroupSettingsView(
        contactGroup: contactGroup,
        initialShowAsShortcut: contactGroup == null,
      ),
    );
    // Members may have changed, which the contact groups alone do not show.
    if (mounted) await _loadTargets();
  }

  Future<void> _apply(ContactGroup contactGroup) async {
    final targetGroupIds = await _resolveTargets(contactGroup);
    if (!mounted) return;
    // Tapping a shortcut that is on turns it off again.
    if (_isSelected(targetGroupIds)) {
      for (final groupId in targetGroupIds) {
        widget.updateSelectedGroupIds(groupId, false);
      }
      return;
    }
    await rust_contact_groups.incrementContactGroupUsage(
      transaction: currentDatabaseSession(),
      id: contactGroup.id,
    );
    for (final groupId in widget.selectedGroupIds.toList()) {
      widget.updateSelectedGroupIds(groupId, false);
    }
    for (final groupId in targetGroupIds) {
      widget.updateSelectedGroupIds(groupId, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        children: [
          MyChip(
            tooltip: context.lang.createShortcut,
            onTap: _openSettings,
            label: _contactGroups.isEmpty
                ? Text(context.lang.createShortcut)
                : const MyIcon(MyIcons.addReactionOutlined),
          ),
          for (final contactGroup in _contactGroups) ...[
            const SizedBox(width: 8),
            MyChip(
              tooltip: contactGroup.name,
              selected: _isSelected(_targets[contactGroup.id]),
              onTap: () => _apply(contactGroup),
              onLongPress: () => _openSettings(contactGroup),
              label: Text(
                contactGroup.emoji ?? contactGroup.name,
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

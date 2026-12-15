import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/context_menu/context_menu.helper.dart';

/// Mutes or unmutes a chat. A direct chat is muted through its contact, so
/// one without [directContactId] stays as it is.
Future<void> setChatMuted(
  Group group, {
  required bool muted,
  int? directContactId,
}) async {
  if (group.isDirectChat) {
    if (directContactId == null) return;
    await rust_contacts.updateContact(
      id: directContactId,
      patch: ContactPatch(notificationsMuted: muted),
      transaction: currentDatabaseSession(),
    );
  } else {
    await rust_groups.updateGroup(
      id: group.groupId,
      patch: GroupPatch(notificationsMuted: muted),
      transaction: currentDatabaseSession(),
    );
  }
}

Future<void> setChatPinned(Group group, {required bool pinned}) {
  return rust_groups.updateGroup(
    id: group.groupId,
    patch: GroupPatch(pinned: pinned),
    transaction: currentDatabaseSession(),
  );
}

Future<void> setChatArchived(Group group, {required bool archived}) {
  return rust_groups.updateGroup(
    id: group.groupId,
    patch: GroupPatch(archived: archived),
    transaction: currentDatabaseSession(),
  );
}

/// Asks first, then deletes every message of the chat.
Future<void> confirmAndClearChat(BuildContext context, Group group) async {
  final ok = await showDestructiveConfirmDialog(
    context,
    title: context.lang.deleteChatHistoryTitle,
    body: context.lang.groupContextMenuDeleteGroup,
    confirmLabel: context.lang.delete,
  );
  if (!ok) return;
  await rust_messages.clearChatMessages(
    group: group.groupId,
    transaction: currentDatabaseSession(),
  );
}

class GroupContextMenu extends StatelessWidget {
  const GroupContextMenu({
    required this.group,
    required this.child,
    this.directContactId,
    this.muted,
    super.key,
  });
  final Widget child;
  final Group group;

  /// The other person in a direct chat. A direct chat is muted through its
  /// contact, so without it the menu offers no mute entry for one.
  final int? directContactId;

  /// Whether the chat is muted right now. Defaults to the group's own flag.
  final bool? muted;

  @override
  Widget build(BuildContext context) {
    // `late` so the ancestor lookup only runs if the menu is actually
    // opened, rather than once per row on every rebuild.
    late final navigator = Navigator.of(context);
    final isMuted = muted ?? group.notificationsMuted;
    final canMute = !group.isDirectChat || directContactId != null;
    return ContextMenu(
      items: () => [
        if (!group.archived)
          ContextMenuItem(
            title: context.lang.contextMenuArchiveUser,
            onTap: () => setChatArchived(group, archived: true),
            icon: Icons.archive_outlined,
          ),
        if (group.archived)
          ContextMenuItem(
            title: context.lang.contextMenuUndoArchiveUser,
            onTap: () => setChatArchived(group, archived: false),
            icon: Icons.unarchive_outlined,
          ),
        ContextMenuItem(
          title: context.lang.contextMenuOpenChat,
          onTap: () => navigator.context.push(
            Routes.chatsMessages(group.groupId),
            extra: group,
          ),
          icon: FontAwesomeIcons.comments,
        ),
        if (!group.archived)
          ContextMenuItem(
            title: group.pinned
                ? context.lang.contextMenuUnpin
                : context.lang.contextMenuPin,
            onTap: () => setChatPinned(group, pinned: !group.pinned),
            icon: group.pinned
                ? FontAwesomeIcons.thumbtackSlash
                : FontAwesomeIcons.thumbtack,
          ),
        if (canMute)
          ContextMenuItem(
            title: isMuted
                ? context.lang.contextMenuUnmute
                : context.lang.contactMuteNotifications,
            onTap: () => setChatMuted(
              group,
              muted: !isMuted,
              directContactId: directContactId,
            ),
            icon: isMuted ? FontAwesomeIcons.bell : FontAwesomeIcons.bellSlash,
          ),
        ContextMenuItem(
          title: context.lang.delete,
          icon: FontAwesomeIcons.trashCan,
          onTap: () => confirmAndClearChat(navigator.context, group),
        ),
      ],
      child: child,
    );
  }
}

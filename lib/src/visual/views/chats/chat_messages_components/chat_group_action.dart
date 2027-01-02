import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/model/group_enums.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class ChatGroupAction extends StatefulWidget {
  const ChatGroupAction({
    required this.action,
    this.contactsById,
    super.key,
  });

  final GroupHistory action;
  final Map<int, Contact>? contactsById;

  @override
  State<ChatGroupAction> createState() => _ChatGroupActionState();
}

class _ChatGroupActionState extends State<ChatGroupAction> {
  Contact? contact;
  Contact? affectedContact;

  @override
  void initState() {
    super.initState();
    if (widget.contactsById == null) {
      initAsync();
    } else {
      _applyContacts();
    }
  }

  @override
  void didUpdateWidget(ChatGroupAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contactsById != null &&
        widget.contactsById != oldWidget.contactsById) {
      _applyContacts();
    }
  }

  void _applyContacts() {
    contact = widget.action.contactId == null
        ? null
        : widget.contactsById?[widget.action.contactId];
    affectedContact = widget.action.affectedContactId == null
        ? null
        : widget.contactsById?[widget.action.affectedContactId];
  }

  Future<void> initAsync() async {
    if (widget.action.contactId != null) {
      contact = await rust_contacts.getContact(
        id: widget.action.contactId!,
        transaction: currentDatabaseSession(),
      );
    }

    if (widget.action.affectedContactId != null) {
      affectedContact = await rust_contacts.getContact(
        id: widget.action.affectedContactId!,
        transaction: currentDatabaseSession(),
      );
    }

    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    var text = '';
    MyIcons? icon;

    final affected = (affectedContact == null)
        ? context.lang.groupActionYou
        : getContactDisplayName(affectedContact!);
    final affectedR = (affectedContact == null)
        ? context.lang.groupActionYour
        : affected;
    final maker = (contact == null) ? '' : getContactDisplayName(contact!);
    final oldName = widget.action.oldGroupName;
    final newName = widget.action.newGroupName;

    switch (widget.action.type) {
      case GroupActionType.changeDisplayMaxTime:
        final milliseconds =
            widget.action.newDeleteMessagesAfterMilliseconds ?? 0;
        if (isUnlimitedChatDeletion(milliseconds)) {
          text = (contact == null)
              ? context.lang.youChangedDisplayMaxTimeNever
              : context.lang.changeDisplayMaxTimeNever(maker);
        } else {
          final time = formatChatDeletionDuration(context, milliseconds);
          text = (contact == null)
              ? context.lang.youChangedDisplayMaxTime(time)
              : context.lang.changeDisplayMaxTime(time, maker);
        }
        icon = MyIcons.timerOutlined;
      case GroupActionType.updatedGroupName:
        text = (contact == null)
            ? context.lang.youChangedGroupName(newName ?? '')
            : context.lang.makerChangedGroupName(maker, newName ?? '');
        icon = MyIcons.editOutlined;
      case GroupActionType.createdGroup:
        icon = MyIcons.editSquare;
        text = (contact == null)
            ? context.lang.youCreatedGroup
            : context.lang.makerCreatedGroup(maker);
      case GroupActionType.removedMember:
        icon = MyIcons.personRemove;
        text = (contact == null)
            ? context.lang.youRemovedMember(affected)
            : context.lang.makerRemovedMember(affected, maker);
      case GroupActionType.addMember:
        icon = MyIcons.personAddAlt1Outlined;
        text = (contact == null)
            ? context.lang.youAddedMember(affected)
            : context.lang.makerAddedMember(affected, maker);
      case GroupActionType.promoteToAdmin:
        icon = MyIcons.keyRounded;
        text = (contact == null)
            ? context.lang.youMadeAdmin(affected)
            : context.lang.makerMadeAdmin(affected, maker);
      case GroupActionType.demoteToMember:
        icon = MyIcons.keyRounded;
        text = (contact == null)
            ? context.lang.youRevokedAdminRights(affected)
            : context.lang.makerRevokedAdminRights(affectedR, maker);
      case GroupActionType.leftGroup:
        icon = MyIcons.personRemove;
        text = (contact == null)
            ? context.lang.youLeftGroup
            : context.lang.makerLeftGroup(maker);
      case GroupActionType.updatedContactUsername:
        if (contact != null && oldName != null && newName != null) {
          icon = MyIcons.personEdit;
          text = context.lang.makerChangedUsername(maker, oldName, newName);
        }
      case GroupActionType.updatedContactDisplayName:
        if (contact != null && oldName != null && newName != null) {
          icon = MyIcons.personEdit;
          text = context.lang.makerChangedDisplayName(maker, oldName, newName);
        }
      case GroupActionType.unknownAdminKey:
        icon = MyIcons.warningAmberRounded;
        text = context.lang.groupActionUnknownAdminKey;
      case null:
        break;
    }

    if (text.isEmpty) return const SizedBox.shrink();

    // Styled like ChatDateChip so system notices read as one family.
    return Center(
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        decoration: BoxDecoration(
          color: context.color.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
        margin: const EdgeInsets.only(top: 4, bottom: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              MyIcon(
                icon,
                size: 11,
                color: context.color.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: context.color.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

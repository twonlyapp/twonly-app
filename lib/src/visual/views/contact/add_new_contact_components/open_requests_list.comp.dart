import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/verification_badge.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/friend_suggestions.comp.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/request_card.comp.dart';

class OpenRequestsListComp extends StatelessWidget {
  const OpenRequestsListComp({
    required this.contacts,
    required this.relations,
    super.key,
  });
  final List<Contact> contacts;
  final AnnouncedUsersWithRelations relations;

  Future<void> _cancelRequest(Contact contact) async {
    const update = ContactPatch(deletedByUser: true);
    await rust_contacts.updateContact(
      id: contact.userId,
      patch: update,
      transaction: currentDatabaseSession(),
    );
  }

  Future<void> _block(BuildContext context, Contact contact) async {
    final block = await showAlertDialog(
      context,
      context.lang.contactBlockTitle(getContactDisplayName(contact)),
      context.lang.contactBlockBody,
    );
    if (block && context.mounted) {
      await rust_contacts.updateContact(
        id: contact.userId,
        patch: const ContactPatch(blocked: true),
        transaction: currentDatabaseSession(),
      );
    }
  }

  Future<void> _accept(Contact contact) async {
    await rust_contacts.updateContact(
      id: contact.userId,
      patch: const ContactPatch(accepted: true, requested: false),
      transaction: currentDatabaseSession(),
    );
    await rust_groups.createDirectGroup(
      contact: contact.userId,
      ownId: userService.currentUser.userId,
      patch: GroupPatch(groupName: getContactDisplayName(contact)),
      transaction: currentDatabaseSession(),
    );
    await RustApi.sendEncryptedContent(
      contactId: contact.userId,
      content: EncryptedContent(
        contactRequest: EncryptedContent_ContactRequest(
          type: EncryptedContent_ContactRequest_Type.ACCEPT,
        ),
      ).writeToBuffer(),
      onlySendIfNoReceiptsAreOpen: false,
      onlyReturnEncryptedData: false,
      blocking: true,
    );
    await RustApi.sendContactProfile(contactId: contact.userId);
  }

  Future<void> _decline(Contact contact) async {
    await RustApi.sendEncryptedContent(
      contactId: contact.userId,
      content: EncryptedContent(
        contactRequest: EncryptedContent_ContactRequest(
          type: EncryptedContent_ContactRequest_Type.REJECT,
        ),
      ).writeToBuffer(),
      onlySendIfNoReceiptsAreOpen: false,
      onlyReturnEncryptedData: false,
      blocking: true,
    );
    await rust_contacts.updateContact(
      id: contact.userId,
      patch: const ContactPatch(
        accepted: false,
        requested: false,
        deletedByUser: true,
      ),
      transaction: currentDatabaseSession(),
    );
  }

  Widget _subtitle(BuildContext context, Contact contact) {
    final style = TextStyle(
      fontSize: 12,
      height: 1.3,
      color: context.color.onSurfaceVariant,
    );
    if (!contact.requested) {
      return Row(
        children: [
          MyIcon(MyIcons.scheduleRounded, size: 14, color: style.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(context.lang.searchUserNamePending, style: style),
          ),
        ],
      );
    }
    for (final relation in relations.entries) {
      if (relation.key.announcedUserId == contact.userId) {
        return RichText(
          text: TextSpan(
            children: buildFriendsListText(context, relation.value),
            style: style,
          ),
        );
      }
    }
    return Text(context.lang.openRequestsIncomingSubtitle, style: style);
  }

  @override
  Widget build(BuildContext context) {
    if (contacts.isEmpty) return const SizedBox.shrink();
    // Requests waiting for an answer come before the ones the user sent.
    final sorted = [
      ...contacts.where((c) => c.requested),
      ...contacts.where((c) => !c.requested),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RequestSectionHeader(
          context.lang.searchUsernameNewFollowerTitle,
          count: contacts.length,
        ),
        ...sorted.map((contact) {
          final incoming = contact.requested;
          return RequestCard(
            key: ValueKey(contact.userId),
            avatar: AvatarIcon(contactId: contact.userId, fontSize: 22),
            title: Row(
              children: [
                Flexible(child: Text(contact.username)),
                const SizedBox(width: 4),
                VerificationBadgeComp(contact: contact),
              ],
            ),
            subtitle: _subtitle(context, contact),
            onDismiss: incoming ? null : () => _cancelRequest(contact),
            actions: incoming
                ? [
                    Expanded(
                      child: RequestCardButton(
                        primary: true,
                        icon: const MyIcon(MyIcons.checkRounded),
                        label: context.lang.contactActionAccept,
                        onPressed: () => _accept(contact),
                      ),
                    ),
                    Expanded(
                      child: RequestCardButton(
                        icon: const MyIcon(MyIcons.closeRounded),
                        label: context.lang.contactActionDecline,
                        onPressed: () => _decline(contact),
                      ),
                    ),
                    RequestCardButton(
                      icon: const MyIcon(MyIcons.blockRounded),
                      label: context.lang.contactActionBlock,
                      foregroundColor: context.color.error,
                      onPressed: () => _block(context, contact),
                    ),
                  ]
                : const [],
          );
        }),
      ],
    );
  }
}

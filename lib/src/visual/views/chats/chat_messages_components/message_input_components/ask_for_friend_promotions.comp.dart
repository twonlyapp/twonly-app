import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/share_additional.bottom_sheet.dart'
    show pickAndShareContacts;

class AskForFriendPromotionsComp extends StatefulWidget {
  const AskForFriendPromotionsComp({
    required this.group,
    super.key,
  });

  final Group group;

  @override
  State<AskForFriendPromotionsComp> createState() =>
      _AskForFriendPromotionsCompState();
}

class _AskForFriendPromotionsCompState
    extends State<AskForFriendPromotionsComp> {
  Contact? _contact;
  int _watchGeneration = 0;
  StreamSubscription<Contact?>? _subscription;

  @override
  void initState() {
    super.initState();
    _initContactWatcher();
  }

  @override
  void didUpdateWidget(AskForFriendPromotionsComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.groupId != widget.group.groupId) {
      _initContactWatcher();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _initContactWatcher() async {
    final generation = ++_watchGeneration;
    await _subscription?.cancel();
    if (!mounted || generation != _watchGeneration) return;
    if (!widget.group.isDirectChat) {
      setState(() {
        _contact = null;
      });
      return;
    }

    final members = joinedGroupContacts(
      await watchRustDatabase(
        (control) => rust_groups.watchGroupContacts(
          input: db_groups.GroupMembersQuery(
            groupId: widget.group.groupId,
            orderForChats: true,
          ),
          control: control,
        ),
      ).first,
    ).map((row) => row.$1).toList(growable: false);
    if (!mounted || generation != _watchGeneration) return;
    if (members.isEmpty) {
      setState(() {
        _contact = null;
      });
      return;
    }

    final contactId = members.first.userId;
    _subscription =
        watchRustDatabase(
          (control) => rust_contacts.watchContacts(
            input: db_contacts.ContactQuery(
              filter: db_contacts.ContactFilter.ids,
              ids: Int64List.fromList([contactId].toList()),
            ),
            control: control,
          ),
        ).map((rows) => rows.isEmpty ? null : rows.single).listen((
          contact,
        ) {
          if (mounted && generation == _watchGeneration) {
            setState(() {
              _contact = contact;
            });
          }
        });
  }

  Future<void> _dismiss(Contact contact) async {
    await rust_contacts.updateContact(
      id: contact.userId,
      patch: ContactPatch(
        askForFriendPromotions: NullableInt(
          value: databaseNullableFlag(false),
        ),
      ),
      transaction: currentDatabaseSession(),
    );
  }

  /// Settles the hint as soon as the button is used, shared or not, then
  /// opens the contact picker.
  Future<void> _share(Contact contact) async {
    final group = widget.group;
    final pickerContext = context;
    unawaited(_dismiss(contact));
    await pickAndShareContacts(pickerContext, group);
  }

  @override
  Widget build(BuildContext context) {
    final contact = _contact;
    final show = contact != null && contact.askForFriendPromotions == true;
    // Slides in once when it appears and folds away when settled, without
    // any motion in between.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.2),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
      ),
      child: show
          ? _buildCard(context, contact)
          : const SizedBox(key: ValueKey('hidden'), width: double.infinity),
    );
  }

  Widget _buildCard(BuildContext context, Contact contact) {
    return Container(
      key: ValueKey(contact.userId),
      // Lines up with the composer below it.
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        // A soft wash of the brand colour instead of grey, so the card and
        // its button read as one suggestion.
        color: Color.alphaBlend(
          context.color.primary.withAlpha(22),
          context.color.surface,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AvatarIcon(contactId: contact.userId, fontSize: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.lang.askForFriendPromotionsTitle(
                    contact.displayName ?? contact.username,
                  ),
                  style: TextStyle(
                    color: context.color.onSurface,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.lang.askForFriendPromotionsSubtitle,
                  style: TextStyle(
                    color: context.color.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 10),
                // Starts where the text does, so it sits on the same edge.
                MyButton(
                  variant: MyButtonVariant.primaryDense,
                  onPressed: () => _share(contact),
                  child: Text(context.lang.askForFriendPromotionsButton),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: () => _dismiss(contact),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            icon: FaIcon(
              FontAwesomeIcons.xmark,
              size: 14,
              color: context.color.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/typing_indicator.dart';

/// Whether the member has this webxdc instance on screen right now.
bool hasWebxdcOpen(GroupMember member, String instanceId) =>
    member.openWebxdcInstance == instanceId && hasChatOpen(member);

/// Who else has this webxdc app open, for the title bar of its screen.
///
/// A direct chat always shows the other person, faded while they are away, so
/// the title bar keeps its layout. A group shows only the members who are here.
///
/// Drawn by twonly around the app: the app itself is never told who is online.
class WebxdcPresence extends StatefulWidget {
  const WebxdcPresence({
    required this.groupId,
    required this.instanceId,
    super.key,
  });

  final String groupId;
  final String instanceId;

  @override
  State<WebxdcPresence> createState() => _WebxdcPresenceState();
}

class _WebxdcPresenceState extends State<WebxdcPresence> {
  static const _maxAvatars = 3;

  StreamSubscription<List<(Contact, GroupMember)>>? _membersSub;
  Timer? _expiry;
  bool? _isDirectChat;
  List<(Contact, GroupMember)> _members = [];
  List<int> _here = [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadGroup());
    _membersSub =
        watchRustDatabase(
          (control) => rust_groups
              .watchGroupContacts(
                input: GroupMembersQuery(groupId: widget.groupId),
                control: control,
              )
              .map(joinedGroupContacts),
        ).listen(
          (members) {
            if (!mounted) return;
            final self = userService.currentUser.userId;
            setState(() {
              _members = [
                for (final entry in members)
                  if (entry.$1.userId != self) entry,
              ];
              _here = _membersHere();
            });
          },
          onError: (Object error) =>
              Log.warn('watching who has a webxdc app open failed: $error'),
        );
    // Announcements end by not being repeated, which changes no row.
    _expiry = Timer.periodic(const Duration(seconds: 1), (_) {
      final here = _membersHere();
      if (!listEquals(here, _here)) setState(() => _here = here);
    });
  }

  @override
  void dispose() {
    unawaited(_membersSub?.cancel());
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _loadGroup() async {
    try {
      final group = await rust_groups.getGroup(
        id: widget.groupId,
        transaction: currentDatabaseSession(),
      );
      if (mounted) setState(() => _isDirectChat = group?.isDirectChat);
    } catch (error) {
      Log.warn('loading the chat of a webxdc app failed: $error');
    }
  }

  List<int> _membersHere() => [
    for (final (contact, member) in _members)
      if (hasWebxdcOpen(member, widget.instanceId)) contact.userId,
  ];

  @override
  Widget build(BuildContext context) {
    final isDirectChat = _isDirectChat;
    if (isDirectChat == null) return const SizedBox.shrink();

    final shown = [
      for (final (contact, _) in _members)
        if (isDirectChat || _here.contains(contact.userId)) contact,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    final hidden = shown.length - _maxAvatars;

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, contact) in shown.take(_maxAvatars).indexed)
            Align(
              key: ValueKey(contact.userId),
              // Everyone after the first overlaps the one before.
              widthFactor: index == 0 ? 1 : 0.7,
              alignment: AlignmentDirectional.centerEnd,
              child: _PresenceAvatar(
                contact: contact,
                isHere: _here.contains(contact.userId),
              ),
            ),
          if (hidden > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 5),
              child: Text(
                '+$hidden',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PresenceAvatar extends StatelessWidget {
  const _PresenceAvatar({required this.contact, required this.isHere});

  final Contact contact;
  final bool isHere;

  @override
  Widget build(BuildContext context) {
    final name = getContactDisplayName(contact);
    return Semantics(
      label: isHere ? context.lang.webxdcMemberIsHere(name) : name,
      excludeSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedOpacity(
            opacity: isHere ? 1 : 0.4,
            duration: const Duration(milliseconds: 250),
            child: AvatarIcon(contactId: contact.userId, fontSize: 15),
          ),
          if (isHere)
            const PositionedDirectional(
              end: -2,
              bottom: -2,
              child: WebxdcPresenceDot(),
            ),
        ],
      ),
    );
  }
}

/// The green dot on the avatar of someone who is here.
///
/// Pulses a few times when they arrive and then rests. An endless animation
/// would make Flutter draw every frame for as long as the app is open, on top
/// of what the app itself draws.
class WebxdcPresenceDot extends StatefulWidget {
  const WebxdcPresenceDot({super.key});

  @override
  State<WebxdcPresenceDot> createState() => _WebxdcPresenceDotState();
}

class _WebxdcPresenceDotState extends State<WebxdcPresenceDot>
    with SingleTickerProviderStateMixin {
  static const _size = 11.0;
  static const _pulses = 4;

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!MediaQuery.disableAnimationsOf(context)) {
      _pulse.repeat(count: _pulses);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.color.primary;
    return SizedBox.square(
      dimension: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Grows out from behind the dot while it fades away.
          Positioned.fill(
            child: FadeTransition(
              opacity: Tween<double>(begin: 0.6, end: 0).animate(_pulse),
              child: ScaleTransition(
                scale: Tween<double>(begin: 1, end: 2.1).animate(_pulse),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  width: 2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

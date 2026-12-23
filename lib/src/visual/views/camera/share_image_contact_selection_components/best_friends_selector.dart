import 'dart:collection';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/elements/headline.element.dart';

class BestFriendsSelector extends StatelessWidget {
  const BestFriendsSelector({
    required this.groups,
    required this.selectedGroupIds,
    required this.updateSelectedGroupIds,
    required this.title,
    required this.showSelectAll,
    this.contactsFor,
    this.flameFor,
    super.key,
  });
  final List<Group> groups;
  final HashSet<String> selectedGroupIds;
  final void Function(String, bool) updateSelectedGroupIds;
  final String title;
  final bool showSelectAll;
  final List<ChatListContact> Function(Group group)? contactsFor;
  final FlameState Function(Group group)? flameFor;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) {
      return Container();
    }
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: HeadLineComp(title),
            ),
            if (showSelectAll)
              GestureDetector(
                onTap: () {
                  for (final group in groups) {
                    updateSelectedGroupIds(group.groupId, true);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outline.withAlpha(50),
                    boxShadow: [
                      BoxShadow(
                        blurRadius: 10.9,
                        color: context.color.shadow.withValues(alpha: 0.1),
                      ),
                    ],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    context.lang.shareImagedSelectAll,
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
          ],
        ),
        Column(
          spacing: 8,
          children: List.generate(
            (groups.length + 1) ~/ 2,
            (rowIndex) {
              final firstUserIndex = rowIndex * 2;
              final secondUserIndex = firstUserIndex + 1;
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Expanded(
                    child: UserCheckbox(
                      key: ValueKey(groups[firstUserIndex].groupId),
                      isChecked: selectedGroupIds.contains(
                        groups[firstUserIndex].groupId,
                      ),
                      group: groups[firstUserIndex],
                      onChanged: updateSelectedGroupIds,
                      chatContacts: contactsFor?.call(groups[firstUserIndex]),
                      flameState: flameFor?.call(groups[firstUserIndex]),
                    ),
                  ),
                  if (secondUserIndex < groups.length)
                    Expanded(
                      child: UserCheckbox(
                        key: ValueKey(groups[secondUserIndex].groupId),
                        isChecked: selectedGroupIds.contains(
                          groups[secondUserIndex].groupId,
                        ),
                        group: groups[secondUserIndex],
                        onChanged: updateSelectedGroupIds,
                        chatContacts: contactsFor?.call(
                          groups[secondUserIndex],
                        ),
                        flameState: flameFor?.call(groups[secondUserIndex]),
                      ),
                    )
                  else
                    Expanded(
                      child: Container(),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class UserCheckbox extends StatelessWidget {
  const UserCheckbox({
    required this.group,
    required this.onChanged,
    required this.isChecked,
    this.chatContacts,
    this.flameState,
    super.key,
  });
  final Group group;
  final void Function(String, bool) onChanged;
  final bool isChecked;

  /// From the parent's watches; without them the avatar and the flame each
  /// watch the database for this one chat.
  final List<ChatListContact>? chatContacts;
  final FlameState? flameState;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 3,
      ), // Padding inside the container
      child: GestureDetector(
        onTap: () {
          onChanged(group.groupId, !isChecked);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.outline.withAlpha(50),
            boxShadow: [
              BoxShadow(
                blurRadius: 10.9,
                color: context.color.shadow.withValues(alpha: 0.1),
              ),
            ],
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              AvatarIcon(
                group: chatContacts == null ? group : null,
                chatContacts: chatContacts,
                fontSize: 12,
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        substringBy(group.groupName, 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                  FlameCounterWidget(
                    groupId: group.groupId,
                    state: flameState,
                    // Pinned and best friends are many streaks at once.
                    animate: false,
                  ),
                ],
              ),
              Expanded(child: Container()),
              Checkbox.adaptive(
                value: isChecked,
                side: WidgetStateBorderSide.resolveWith(
                  (states) {
                    if (states.contains(WidgetState.selected)) {
                      return const BorderSide(width: 0);
                    }
                    return BorderSide(
                      color: Theme.of(context).colorScheme.outline,
                    );
                  },
                ),
                onChanged: (value) {
                  onChanged(group.groupId, value ?? false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

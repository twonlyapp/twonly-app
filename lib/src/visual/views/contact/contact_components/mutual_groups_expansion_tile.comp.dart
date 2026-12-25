import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class MutualGroupsExpansionTileComp extends StatefulWidget {
  const MutualGroupsExpansionTileComp({
    required this.contact,
    super.key,
  });

  final Contact contact;

  @override
  State<MutualGroupsExpansionTileComp> createState() =>
      _MutualGroupsExpansionTileCompState();
}

class _MutualGroupsExpansionTileCompState
    extends State<MutualGroupsExpansionTileComp> {
  List<Group> _groups = [];
  late StreamSubscription<List<Group>> _streamGroups;
  bool? _hasInitializedExpanded;

  @override
  void initState() {
    super.initState();
    _streamGroups =
        watchRustDatabase(
          (control) => rust_groups.watchGroups(
            input: db_groups.GroupQuery(
              filter: db_groups.GroupFilter.nonDirectForContact,
              contactId: widget.contact.userId,
            ),
            control: control,
          ),
        ).listen((groupsList) {
          if (!mounted) return;
          setState(() {
            _groups = groupsList;
            _groups.sort((a, b) {
              return b.totalMediaCounter.compareTo(a.totalMediaCounter);
            });
            _hasInitializedExpanded ??= true;
          });
        });
  }

  @override
  void dispose() {
    _streamGroups.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_hasInitializedExpanded == null || _groups.isEmpty) {
      return const SizedBox.shrink();
    }

    return ExpansionTile(
      key: PageStorageKey<String>('mutual_groups_${widget.contact.userId}'),
      shape: const RoundedRectangleBorder(),
      backgroundColor: context.color.surfaceContainer,
      collapsedShape: const RoundedRectangleBorder(),
      onExpansionChanged: (expanded) {
        setState(() {});
      },
      leading: Padding(
        padding: const EdgeInsets.only(left: 14, right: 14),
        child: SizedBox(
          width: 20,
          height: 20,
          child: MyIcon(
            MyIcons.groupOutlined,
            size: 16,
            color: context.color.onSurfaceVariant,
          ),
        ),
      ),
      title: Text(
        context.lang.mutualGroupsTitle(_groups.length),
        style: TextStyle(
          color: context.color.onSurface,
        ),
      ),
      children: _groups.map((group) {
        return ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          leading: AvatarIcon(
            group: group,
            fontSize: 14,
          ),
          title: Text(
            group.groupName,
            style: TextStyle(
              color: context.color.onSurface,
              fontWeight: FontWeight.w400,
            ),
          ),
          onTap: () {
            context.push(
              Routes.chatsMessages(group.groupId),
              extra: group,
            );
          },
        );
      }).toList(),
    );
  }
}

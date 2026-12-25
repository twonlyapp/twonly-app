import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/context_menu/context_menu.helper.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class UserContextMenu extends StatelessWidget {
  const UserContextMenu({
    required this.contact,
    required this.child,
    super.key,
  });
  final Widget child;
  final Contact contact;

  @override
  Widget build(BuildContext context) {
    // `late` so the ancestor lookup only runs if the menu is actually
    // opened, rather than once per row on every rebuild.
    late final navigator = Navigator.of(context);
    return ContextMenu(
      minWidth: 150,
      items: () => [
        ContextMenuItem(
          title: context.lang.contextMenuUserProfile,
          onTap: () =>
              navigator.context.push(Routes.profileContact(contact.userId)),
          icon: MyIcons.personOutline,
        ),
      ],
      child: child,
    );
  }
}

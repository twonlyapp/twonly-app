import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// Shown next to the name of a muted contact or group.
class MutedIcon extends StatelessWidget {
  const MutedIcon({super.key, this.size = 14});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: context.lang.contactMuteNotifications,
      child: MyIcon(
        MyIcons.notificationsOffOutlined,
        size: size,
        color: context.color.onSurfaceVariant,
      ),
    );
  }
}

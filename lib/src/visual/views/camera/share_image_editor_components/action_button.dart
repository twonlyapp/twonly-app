import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class ActionButton extends StatelessWidget {
  const ActionButton(
    this.icon, {
    required this.tooltipText,
    super.key,
    this.onPressed,
    this.color,
    this.disable = false,
  });
  final VoidCallback? onPressed;

  final MyIcons icon;
  final Color? color;
  final String tooltipText;
  final bool disable;

  @override
  Widget build(BuildContext context) {
    final tint = disable
        ? context.appColor(AppColor.mediaForegroundMuted)
        : color ?? context.appColor(AppColor.mediaForeground);
    final shadows = [
      Shadow(
        color: context.appColor(AppColor.mediaScrim),
        blurRadius: 2.5,
        offset: const Offset(0, 0.65),
      ),
    ];
    return Tooltip(
      message: tooltipText,
      child: IconButton(
        icon: MyIcon(icon, size: 30, color: tint, shadows: shadows),
        onPressed: () {
          if (!disable && onPressed != null) onPressed!();
        },
      ),
    );
  }
}

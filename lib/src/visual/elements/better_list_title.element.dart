import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class BetterListTile extends StatelessWidget {
  const BetterListTile({
    this.text,
    this.textWidget,
    this.onTap,
    this.icon,
    this.leading,
    super.key,
    this.color,
    this.subtitle,
    this.trailing,
    this.iconSize = 20,
    this.padding,
  });
  final MyIcons? icon;
  final Widget? leading;
  final Widget? trailing;
  final String? text;
  final Widget? textWidget;
  final Widget? subtitle;
  final Color? color;
  final VoidCallback? onTap;
  final double iconSize;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: SizedBox(
        width: 50,
        child: Center(
          child:
              leading ??
              (icon == null
                  ? SizedBox.square(dimension: iconSize)
                  : MyIcon(icon!, size: iconSize, color: color)),
        ),
      ),
      trailing: trailing,
      title: text != null
          ? Text(
              text!,
              style: TextStyle(color: color),
            )
          : textWidget,
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}

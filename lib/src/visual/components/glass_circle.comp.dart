import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground, selectedIndicatorColor;

/// A round button of the menu bar's frosted glass, tinted like its selection
/// pill while [selected]. Wrap it in a GlassPress for press feedback.
class GlassCircle extends StatelessWidget {
  const GlassCircle({
    required this.icon,
    this.selected = false,
    this.size = 44,
    super.key,
  });

  final Widget icon;
  final bool selected;
  final double size;

  static const _animDuration = Duration(milliseconds: 260);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: FrostedBackground(radius: size / 2),
          ),
          Positioned.fill(
            child: AnimatedContainer(
              duration: _animDuration,
              decoration: BoxDecoration(
                color: selected
                    ? selectedIndicatorColor(context)
                    : selectedIndicatorColor(context).withAlpha(0),
                shape: BoxShape.circle,
              ),
            ),
          ),
          icon,
        ],
      ),
    );
  }
}

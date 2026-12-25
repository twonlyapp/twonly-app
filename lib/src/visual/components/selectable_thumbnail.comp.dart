import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// A grid tile that can be picked. A picked tile shrinks into a tinted frame
/// with rounded corners and a filled check, so a selection reads at a glance
/// even while a finger sweeps over many tiles at once.
class SelectableThumbnailComp extends StatelessWidget {
  const SelectableThumbnailComp({
    required this.child,
    required this.isSelected,
    this.selectionMode = true,
    super.key,
  });

  final Widget child;
  final bool isSelected;
  final bool selectionMode;

  static const Duration _duration = Duration(milliseconds: 220);

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return AnimatedContainer(
      duration: _duration,
      curve: Curves.easeOutCubic,
      color: isSelected
          ? colors.primary.withValues(alpha: 0.18)
          : colors.primary.withValues(alpha: 0),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedPadding(
            duration: _duration,
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.all(isSelected ? 8 : 0),
            child: AnimatedContainer(
              duration: _duration,
              curve: Curves.easeOutCubic,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(isSelected ? 12 : 0),
              ),
              child: child,
            ),
          ),
          PositionedDirectional(
            top: 6,
            start: 6,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: _duration,
                curve: Curves.easeOut,
                opacity: selectionMode ? 1 : 0,
                child: AnimatedScale(
                  duration: _duration,
                  curve: Curves.easeOutBack,
                  scale: selectionMode ? 1 : 0.6,
                  child: _SelectionCheck(isSelected: isSelected),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A ring while the tile is not picked, a filled check once it is.
class _SelectionCheck extends StatelessWidget {
  const _SelectionCheck({required this.isSelected});

  final bool isSelected;

  static const double _size = 22;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final foreground = context.appColor(AppColor.mediaForeground);
    final shadow = [
      BoxShadow(
        color: context.appColor(AppColor.mediaScrim).withValues(alpha: 0.35),
        blurRadius: 4,
      ),
    ];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: isSelected
          ? Container(
              key: const ValueKey(true),
              width: _size,
              height: _size,
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
                border: Border.all(color: foreground, width: 2),
                boxShadow: shadow,
              ),
              child: MyIcon(MyIcons.check, size: 14, color: colors.onPrimary),
            )
          : Container(
              key: const ValueKey(false),
              width: _size,
              height: _size,
              decoration: BoxDecoration(
                color: context
                    .appColor(AppColor.mediaScrim)
                    .withValues(alpha: 0.2),
                shape: BoxShape.circle,
                border: Border.all(color: foreground, width: 2),
                boxShadow: shadow,
              ),
            ),
    );
  }
}

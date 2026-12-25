import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';

/// Lays out [EmojiChoice] boxes: as many columns as fit, each at most 80
/// wide. Use with 16 padding around the grid.
const emojiChoiceGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 80,
  mainAxisSpacing: 8,
  crossAxisSpacing: 8,
);

/// One emoji to pick in a grid, outlined while picked.
class EmojiChoice extends StatelessWidget {
  const EmojiChoice({
    required this.emoji,
    required this.selected,
    required this.onTap,
    this.animate = true,
    super.key,
  });

  final String emoji;
  final bool selected;
  final bool animate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: emoji,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? context.color.primary : Colors.transparent,
              width: 2,
            ),
            color: selected
                ? context.color.primary.withValues(alpha: 0.08)
                : context.color.surfaceContainerHighest,
          ),
          // As in the quick reactions: only the picked one moves, dozens of
          // animations at once would redraw the page on every frame. The
          // others are text, since some animations start with an empty frame.
          child: selected && animate
              ? SizedBox(
                  width: 40,
                  height: 40,
                  child: EmojiAnimationComp(emoji: emoji),
                )
              : Text(emoji, style: const TextStyle(fontSize: 32)),
        ),
      ),
    );
  }
}

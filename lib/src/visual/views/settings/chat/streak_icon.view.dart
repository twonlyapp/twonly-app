import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/emoji_choice.comp.dart';
import 'package:twonly/src/visual/components/emoji_picker.bottom.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/pro_badge.element.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';

/// Picks the emoji shown with every streak counter. The emoji with an
/// animation come first; any other one is a tap on "More emoji" away.
class StreakIconView extends StatelessWidget {
  const StreakIconView({super.key});

  static Future<void> _select(BuildContext context, String emoji) async {
    // Back to the default is free, so a pick from a former plan can go.
    if (emoji != defaultStreakEmoji && !canPickStreakIcon()) {
      await context.push(Routes.settingsSubscription);
      return;
    }
    await UserService.update(
      // The default stays unset, so it follows if the default ever changes.
      (user) => user.streakEmoji = emoji == defaultStreakEmoji ? null : emoji,
    );
  }

  Future<void> _pickOther(BuildContext context) async {
    if (!canPickStreakIcon()) {
      await context.push(Routes.settingsSubscription);
      return;
    }
    final result = await showModalBottomSheet<dynamic>(
      isScrollControlled: true,
      context: context,
      backgroundColor: context.color.surface,
      builder: (context) => const EmojiPickerBottom(),
    );
    if (result is EmojiLayerData && result.text.isNotEmpty && context.mounted) {
      await _select(context, result.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final emojis = EmojiAnimationComp.animatedIconKeys;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(lang.settingsStreakIconTitle)),
            const SizedBox(width: 8),
            const ProBadge(),
          ],
        ),
      ),
      body: StreakIconStyleBuilder(
        builder: (context, style) {
          final animated = EmojiAnimationComp.animatedIcons.containsKey(
            style.emoji,
          );
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  child: Column(
                    children: [
                      _Preview(style: style),
                      if (!animated) ...[
                        const SizedBox(height: 8),
                        Text(
                          lang.streakIconNoAnimation,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.color.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Text(
                        lang.streakIconExplanation,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: context.color.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverGrid.builder(
                  gridDelegate: emojiChoiceGridDelegate,
                  itemCount: emojis.length,
                  itemBuilder: (context, index) {
                    final emoji = emojis[index];
                    return EmojiChoice(
                      emoji: emoji,
                      selected: emoji == style.emoji,
                      animate: style.animate,
                      onTap: () => _select(context, emoji),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  child: Center(
                    child: MyButton(
                      variant: MyButtonVariant.secondaryDense,
                      onPressed: () => _pickOther(context),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (animated)
                            const MyIcon(MyIcons.addReactionOutlined)
                          else
                            // The picked emoji is not in the grid: show it
                            // here.
                            Text(
                              style.emoji,
                              style: const TextStyle(fontSize: 20),
                            ),
                          const SizedBox(width: 8),
                          Text(lang.streakIconMoreEmoji),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A streak as the chat list shows it, with the picked icon.
class _Preview extends StatelessWidget {
  const _Preview({required this.style});

  final StreakIconStyle style;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('42', style: TextStyle(fontSize: 32)),
        const SizedBox(width: 4),
        SizedBox(
          height: 40,
          width: 40,
          child: streakEmojiWidget(style.emoji, animate: style.animate),
        ),
      ],
    );
  }
}

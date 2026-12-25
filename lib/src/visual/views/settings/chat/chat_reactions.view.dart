import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/emoji_choice.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';

class ChatReactionSelectionView extends StatelessWidget {
  const ChatReactionSelectionView({super.key});

  static const _maxSelected = 12;

  /// Cache the emoji keys list once to avoid repeated Map.keys.toList() calls.
  static final List<String> _allEmojis = EmojiAnimationComp.animatedIcons.keys
      .toList();

  static List<String> _selectedFromSession() =>
      userService.currentUser.preSelectedEmojies ?? _allEmojis.sublist(0, 6);

  Future<void> _toggle(BuildContext context, String emoji) async {
    // A copy: the list belongs to the current user until it is saved.
    final selected = List<String>.of(_selectedFromSession());
    if (!selected.remove(emoji)) {
      if (selected.length >= _maxSelected) {
        showSnackbar(context, context.lang.settingsPreSelectedReactionsError);
        return;
      }
      selected.add(emoji);
    }
    await UserService.update((user) => user.preSelectedEmojies = selected);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.lang.settingsPreSelectedReactions)),
      body: StreamBuilder<void>(
        stream: userService.onUserUpdated,
        builder: (context, _) {
          final selected = _selectedFromSession();
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverGrid.builder(
                  gridDelegate: emojiChoiceGridDelegate,
                  itemCount: _allEmojis.length,
                  itemBuilder: (context, index) {
                    final emoji = _allEmojis[index];
                    return EmojiChoice(
                      emoji: emoji,
                      selected: selected.contains(emoji),
                      onTap: () => _toggle(context, emoji),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

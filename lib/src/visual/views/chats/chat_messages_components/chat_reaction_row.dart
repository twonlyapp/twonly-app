import 'dart:io';

import 'package:collection/collection.dart';
import 'package:lottie/lottie.dart' show RenderCache;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/all_reactions.bottom_sheet.dart';

class ReactionRow extends StatelessWidget {
  const ReactionRow({
    required this.reactions,
    required this.message,
    super.key,
  });

  final List<StoredReaction> reactions;
  final StoredMessage message;

  Future<void> _showReactionMenu(BuildContext context) async {
    // ignore: inference_failure_on_function_invocation
    await showModalBottomSheet(
      context: context,
      backgroundColor: context.color.surface,
      builder: (context) {
        return AllReactionsView(
          message: message,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final emojis = <String, (Widget, int)>{};
    for (final reaction in reactions) {
      late Widget child;
      if (EmojiAnimationComp.animatedIcons.containsKey(reaction.emoji)) {
        child = SizedBox(
          height: 18,
          // Every visible reaction plays for as long as the chat is open;
          // replaying cached frames keeps that off the GPU.
          child: EmojiAnimationComp(
            emoji: reaction.emoji,
            renderCache: RenderCache.raster,
          ),
        );
      } else {
        child = SizedBox(
          height: 18,
          child: Center(
            child: Text(
              reaction.emoji,
              style: TextStyle(fontSize: Platform.isIOS ? 18 : 15),
              strutStyle: StrutStyle(
                forceStrutHeight: true,
                height: Platform.isIOS ? 1.6 : 1.3,
              ),
            ),
          ),
        );
      }
      if (emojis.containsKey(reaction.emoji)) {
        emojis[reaction.emoji] = (
          emojis[reaction.emoji]!.$1,
          emojis[reaction.emoji]!.$2 + 1,
        );
      } else {
        emojis[reaction.emoji] = (child, 1);
      }
    }

    if (emojis.isEmpty) return Container();

    var emojisToShow = emojis.values.toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));

    if (emojisToShow.length > 4) {
      emojisToShow = emojisToShow.slice(0, 3).toList()
        ..add(
          (
            SizedBox(
              height: 18,
              child: Transform.translate(
                offset: const Offset(0, -3),
                child: const MyIcon(MyIcons.moreHorizontal),
              ),
            ),
            1,
          ),
        );
    }

    return GestureDetector(
      onTap: () => _showReactionMenu(context),
      child: Container(
        color: Colors.transparent,
        padding: const EdgeInsets.only(bottom: 20, top: 5),
        child: Row(
          mainAxisAlignment: message.senderId == null
              ? MainAxisAlignment.start
              : MainAxisAlignment.end,
          children: emojisToShow.map((entry) {
            return Container(
              padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 5),
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                border: Border.all(),
                borderRadius: BorderRadius.circular(12),
                color: context.appColor(AppColor.reactionBackground),
              ),
              child: Row(
                children: [
                  entry.$1,
                  if (entry.$2 > 1)
                    SizedBox(
                      height: 19,
                      width: 13,
                      child: Text(
                        entry.$2.toString(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: context.appColor(AppColor.onReaction),
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.normal,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

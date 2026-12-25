import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/reactions.dart' as rust_reactions;
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground;
import 'package:twonly/src/visual/views/chats/media_viewer_components/reaction_buttons.comp.dart';

Offset getGlobalOffset(GlobalKey targetKey) {
  final ctx = targetKey.currentContext;
  if (ctx == null) {
    return Offset.zero;
  }
  final renderObject = ctx.findRenderObject();
  if (renderObject is RenderBox) {
    return renderObject.localToGlobal(
      Offset(renderObject.size.width / 2, renderObject.size.height / 2),
    );
  }
  return Offset.zero;
}

/// Reacts to a message. A reaction to a story stays on the story: the story's
/// author sees it there and is told so, and neither chat shows it.
Future<void> sendReaction(
  String groupId,
  String messageId,
  String emoji,
) async {
  await rust_reactions.updateOwnReaction(
    message: messageId,
    emoji: emoji,
    remove: false,
    transaction: currentDatabaseSession(),
  );
  await RustApi.sendEncryptedContentToGroup(
    groupId: groupId,
    content: EncryptedContent(
      reaction: EncryptedContent_Reaction(
        targetMessageId: messageId,
        emoji: emoji,
        remove: false,
      ),
    ).writeToBuffer(),
    onlySendIfNoReceiptsAreOpen: false,
  );
}

Future<void> removeReaction(
  String groupId,
  String messageId,
  String emoji,
) async {
  await rust_reactions.updateOwnReaction(
    message: messageId,
    emoji: emoji,
    remove: true,
    transaction: currentDatabaseSession(),
  );
  await RustApi.sendEncryptedContentToGroup(
    groupId: groupId,
    content: EncryptedContent(
      reaction: EncryptedContent_Reaction(
        targetMessageId: messageId,
        emoji: emoji,
        remove: true,
      ),
    ).writeToBuffer(),
    onlySendIfNoReceiptsAreOpen: false,
  );
}

/// The first row of the media viewer's reactions: the user's own choice from
/// the settings, else the first animated emojis.
List<String> quickReactionEmojis() {
  // Widget tests build menus without a signed-in user.
  final chosen = locator.isRegistered<UserService>()
      ? userService.currentUser.preSelectedEmojies
      : null;
  final source = (chosen == null || chosen.isEmpty)
      ? EmojiAnimationComp.animatedIconKeys
      : chosen;
  return source.take(6).toList();
}

class EmojiReactionWidget extends StatefulWidget {
  const EmojiReactionWidget({
    required this.messageId,
    required this.groupId,
    required this.hide,
    required this.show,
    required this.emoji,
    required this.emojiKey,
    this.selected = false,
    this.compact = false,
    super.key,
  });
  final String messageId;
  final String groupId;
  final void Function() hide;
  final bool show;
  final String emoji;
  final GlobalKey<EmojiFloatWidgetState> emojiKey;

  /// Whether the user already reacted with [emoji]; tapping it takes the
  /// reaction back.
  final bool selected;

  /// Smaller, for the row over the reply field, where the keyboard leaves
  /// less room.
  final bool compact;

  @override
  State<EmojiReactionWidget> createState() => _EmojiReactionWidgetState();
}

class _EmojiReactionWidgetState extends State<EmojiReactionWidget> {
  final GlobalKey _targetKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    // The tap target, also the glass circle behind a chosen reaction.
    final size = widget.compact ? 38.0 : 44.0;
    return GestureDetector(
      key: _targetKey,
      onTap: () async {
        if (widget.selected) {
          await removeReaction(widget.groupId, widget.messageId, widget.emoji);
          if (mounted) widget.hide();
          return;
        }
        await sendReaction(widget.groupId, widget.messageId, widget.emoji);
        if (!mounted) return;
        widget.emojiKey.currentState?.spawn(
          getGlobalOffset(_targetKey),
          widget.emoji,
        );
        widget.hide();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: size,
        height: size,
        child: Stack(
          children: [
            // A chosen reaction sits on the reply field's frosted glass,
            // which stays readable over any photo.
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: widget.selected && widget.show ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: FrostedBackground(radius: size / 2),
              ),
            ),
            Positioned.fill(
              child: AnimatedPadding(
                duration: const Duration(milliseconds: 150),
                padding: EdgeInsets.all(widget.compact ? 5 : 3),
                child: AnimatedOpacity(
                  opacity: widget.show ? 1.0 : 0.0,
                  duration: widget.show
                      ? const Duration(milliseconds: 150)
                      : Duration.zero,
                  child: Offstage(
                    offstage: !widget.show,
                    child: EmojiAnimationComp(
                      emoji: widget.emoji,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

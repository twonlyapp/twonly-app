import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/elements/better_text.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/common.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/friendly_message_time.comp.dart';

class ChatTextEntry extends StatelessWidget {
  const ChatTextEntry({
    required this.message,
    required this.borderRadius,
    required this.info,
    this.contactsById,
    super.key,
  });

  final StoredMessage message;
  final BorderRadius borderRadius;
  final BubbleInfo info;
  final Map<int, Contact>? contactsById;

  @override
  Widget build(BuildContext context) {
    final text = message.content ?? '';

    if (EmojiAnimationComp.supported(text)) {
      return Container(
        constraints: const BoxConstraints(
          maxWidth: 100,
        ),
        padding: const EdgeInsets.symmetric(
          vertical: 4,
          horizontal: 10,
        ),
        child: EmojiAnimationComp(emoji: text),
      );
    }

    final showTime = info.displayTime || message.modifiedAt != null;

    return IntrinsicWidth(
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
          minWidth: info.minWidth,
        ),
        padding: info.padding,
        decoration: BoxDecoration(
          color: info.color,
          borderRadius: borderRadius,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: BetterText(
                    text: info.text,
                    textColor: info.textColor,
                    contactsById: contactsById,
                  ),
                ),
                if (showTime) FriendlyMessageTime(message: message),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

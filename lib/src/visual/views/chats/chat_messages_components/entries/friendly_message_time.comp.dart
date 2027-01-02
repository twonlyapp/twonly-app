import 'package:clock/clock.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_design.comp.dart';

class FriendlyMessageTime extends StatelessWidget {
  const FriendlyMessageTime({
    required this.message,
    this.color,
    super.key,
  });

  final StoredMessage message;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color =
        this.color ??
        context.appColor(
          message.senderId == null
              ? AppColor.chatMessageMetaSent
              : AppColor.chatMessageMeta,
        );
    final statusIcon = _buildStatusIcon(context, color);

    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.modifiedAt != null && !message.isDeletedFromSender)
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: SizedBox(
                height: 10,
                child: MyIcon(
                  MyIcons.editOutlined,
                  color: color,
                  size: 10,
                ),
              ),
            ),
          Text(
            friendlyTime(
              context,
              (message.modifiedAt != null)
                  ? message.modifiedAt!
                  : message.createdAt,
            ),
            style: TextStyle(
              fontSize: 10,
              color: color,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.normal,
            ),
          ),
          ?statusIcon,
        ],
      ),
    );
  }

  Widget? _buildStatusIcon(BuildContext context, Color iconColor) {
    // Red cannot be read on every color a chat design may give the bubble.
    final errorColor = ChatDesignTheme.of(context).sentBubble == null
        ? context.color.error
        : iconColor;
    if (message.senderId == null &&
        (ChatMessageActionScope.maybeOf(context)?.failedMessageIds.contains(
              message.messageId,
            ) ??
            false)) {
      final receiverUnavailable =
          ChatMessageActionScope.maybeOf(context)?.receiverUnavailable ?? false;
      // Media fails for several reasons. Text only fails when the server takes
      // nothing for the contact, or when they have no keys there, meaning they
      // have not opened a current app version, so say so next to the icon.
      if (message.type == MessageType.text.name ||
          message.type == MessageType.webxdcApp.name) {
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MyIcon(
                MyIcons.errorOutline,
                size: 12,
                color: errorColor,
              ),
              const SizedBox(width: 2),
              // Wraps, as a long reason would leave no width for the message.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  receiverUnavailable
                      ? context.lang.userUnavailable
                      : context.lang.messageSendFailedUserInactive,
                  style: TextStyle(
                    fontSize: 10,
                    color: errorColor,
                    decoration: TextDecoration.none,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ),
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Tooltip(
          message: receiverUnavailable
              ? context.lang.userUnavailable
              : context.lang.mediaSendFailed,
          child: MyIcon(
            MyIcons.errorOutline,
            size: 12,
            color: errorColor,
          ),
        ),
      );
    }
    if (message.senderId == null &&
        message.ackByServer == null &&
        (ChatMessageActionScope.maybeOf(context)?.deferredMessageIds.contains(
              message.messageId,
            ) ??
            false)) {
      // The server holds new messages back until the contact fetches the
      // ones already waiting for them. Nothing failed: the app retries.
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Tooltip(
          message: context.lang.messageSendDeferredExplanation,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MyIcon(MyIcons.schedule, size: 12, color: iconColor),
              const SizedBox(width: 2),
              Text(
                context.lang.messageSendDeferred,
                style: TextStyle(
                  fontSize: 10,
                  color: iconColor,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if ((message.type != MessageType.text.name &&
            message.type != MessageType.webxdcApp.name) ||
        message.senderId != null) {
      return null;
    }

    if (message.ackByServer == null) {
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: ThreeRotatingDots(size: 8, color: iconColor),
      );
    }

    if (message.openedByAll != null || message.openedAt != null) {
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: MyIcon(
          MyIcons.eyeFilled,
          size: 8,
          color: iconColor,
        ),
      );
    }

    final sharedAckState = ChatMessageActionScope.maybeOf(context);
    if (sharedAckState != null) {
      return _ackIcon(
        iconColor,
        sharedAckState.ackedMessageIds.contains(message.messageId),
      );
    }

    return StreamBuilder<List<(MessageAction, Contact)>>(
      stream: watchRustDatabase(
        (control) => rust_messages
            .watchMessageActions(id: message.messageId, control: control)
            .map(messageActionsWithContacts),
      ),
      builder: (context, snapshot) {
        final actions = snapshot.data ?? [];
        final hasAckByUser = actions.any(
          (t) => t.$1.type == MessageActionType.ackByUserAt,
        );

        return _ackIcon(iconColor, hasAckByUser);
      },
    );
  }

  Widget _ackIcon(Color iconColor, bool acknowledged) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: MyIcon(
      acknowledged ? MyIcons.doubleCheck : MyIcons.check,
      size: 8,
      color: iconColor,
    ),
  );
}

class ChatMessageActionScope extends InheritedWidget {
  const ChatMessageActionScope({
    required this.ackedMessageIds,
    required super.child,
    this.failedMessageIds = const {},
    this.deferredMessageIds = const {},
    this.receiverUnavailable = false,
    super.key,
  });

  final Set<String> ackedMessageIds;
  final Set<String> failedMessageIds;

  /// Messages the server refused for now because a sending limit was
  /// reached. They stay queued and are retried with a growing delay.
  final Set<String> deferredMessageIds;

  /// The server takes no messages for the contact of this direct chat, which
  /// is then the reason why messages in it failed.
  final bool receiverUnavailable;

  static ChatMessageActionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatMessageActionScope>();

  @override
  bool updateShouldNotify(ChatMessageActionScope oldWidget) =>
      ackedMessageIds != oldWidget.ackedMessageIds ||
      failedMessageIds != oldWidget.failedMessageIds ||
      deferredMessageIds != oldWidget.deferredMessageIds ||
      receiverUnavailable != oldWidget.receiverUnavailable;
}

String friendlyTime(BuildContext context, DateTime dt) {
  final now = clock.now();
  final diff = now.difference(dt);

  if (diff.inMinutes >= 0 && diff.inMinutes < 60) {
    final minutes = diff.inMinutes == 0 ? 1 : diff.inMinutes;
    if (minutes <= 1) {
      return context.lang.now;
    }
    return '$minutes ${context.lang.minutesShort}';
  }

  // Determine 24h vs 12h from system/local settings
  final use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);

  final locale = Localizations.localeOf(context).toString();
  // Building a DateFormat parses a pattern and looks up locale data, which is
  // wasted work when every visible message asks for the same two formats.
  final format = _timeFormats.putIfAbsent(
    '$locale|$use24Hour',
    () => use24Hour ? DateFormat.Hm(locale) : DateFormat.jm(locale),
  );
  return format.format(dt);
}

final Map<String, DateFormat> _timeFormats = {};

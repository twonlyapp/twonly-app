import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:lottie/lottie.dart' show RenderCache;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/mentions.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/mention_text.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/friendly_message_time.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/file_limit_reached.dialog.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_color.dart';

enum MessageSendState {
  received,
  receivedOpened,
  receiving,
  send,
  sendOpened,
  sending,
}

MessageSendState messageSendStateFromMessage(
  StoredMessage msg, {
  bool receiverAcknowledged = false,
}) {
  if (msg.senderId == null) {
    if (msg.openedByAll != null || msg.openedAt != null) {
      return MessageSendState.sendOpened;
    }

    // A receiver acknowledgement also proves the server accepted this send.
    if (msg.ackByServer == null && !receiverAcknowledged) {
      return MessageSendState.sending;
    }
    return MessageSendState.send;
  }

  // message received
  if (msg.openedAt == null) {
    return MessageSendState.received;
  } else {
    return MessageSendState.receivedOpened;
  }
}

class MessageSendStateIcon extends StatefulWidget {
  const MessageSendStateIcon(
    this.messages,
    this.mediaFiles, {
    super.key,
    this.canBeReopened = false,
    this.showDraft = false,
    this.group,
    this.lastReaction,
    this.mainAxisAlignment = MainAxisAlignment.end,
    this.iconBackground,
    this.receiverUnavailable = false,
  });
  final List<StoredMessage> messages;
  final List<MediaFile> mediaFiles;

  /// Put behind the icon where the bubble has a color of its own, which could
  /// be the very color that tells the kind of media.
  final Color? iconBackground;
  final StoredReaction? lastReaction;
  final MainAxisAlignment mainAxisAlignment;
  final bool canBeReopened;

  /// As [ChatMessageActionScope.receiverUnavailable], for use outside of it.
  final bool receiverUnavailable;

  /// Shows the conversation draft in chat list previews.
  final bool showDraft;
  final Group? group;

  @override
  State<MessageSendStateIcon> createState() => _MessageSendStateIconState();
}

class _MessageSendStateIconState extends State<MessageSendStateIcon> {
  Stream<List<MessageAction>>? _deliveryActions;

  @override
  void didUpdateWidget(MessageSendStateIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.messages != oldWidget.messages) _deliveryActions = null;
  }

  @override
  void initState() {
    super.initState();
  }

  Widget getLoaderIcon(Color color) {
    return Row(
      children: [
        SizedBox(
          width: 10,
          height: 10,
          child: CircularProgressIndicator(strokeWidth: 1, color: color),
        ),
        const SizedBox(width: 2),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sharedActions = ChatMessageActionScope.maybeOf(context);
    if (sharedActions != null) {
      return _buildStatus(
        context,
        sharedActions.failedMessageIds,
        sharedActions.ackedMessageIds,
        sharedActions.deferredMessageIds,
      );
    }
    final pendingIds = widget.messages
        .where(
          (m) =>
              m.senderId == null &&
              m.ackByServer == null &&
              m.openedAt == null &&
              !m.isDeletedFromSender,
        )
        .map((m) => m.messageId)
        .toSet();
    if (pendingIds.isEmpty || widget.group?.isDirectChat == false) {
      return _buildStatus(context, const {}, const {}, const {});
    }
    _deliveryActions ??= watchRustDatabase(
      (control) => rust_messages.watchDeliveryActions(
        ids: pendingIds.toList(),
        control: control,
      ),
    );
    return StreamBuilder<List<MessageAction>>(
      stream: _deliveryActions,
      builder: (context, snapshot) => _buildStatus(
        context,
        (snapshot.data ?? [])
            .where((a) => a.type == MessageActionType.sendFailed)
            .map((a) => a.messageId)
            .toSet(),
        (snapshot.data ?? [])
            .where((a) => a.type == MessageActionType.ackByUserAt)
            .map((a) => a.messageId)
            .toSet(),
        (snapshot.data ?? [])
            .where((a) => a.type == MessageActionType.sendDeferred)
            .map((a) => a.messageId)
            .toSet(),
      ),
    );
  }

  Widget _buildStatus(
    BuildContext context,
    Set<String> failedMessageIds,
    Set<String> ackedMessageIds,
    Set<String> deferredMessageIds,
  ) {
    var icons = <Widget>[];
    var text = '';
    Widget? textWidget;
    textWidget = null;
    final kindsAlreadyShown = HashSet<String>();

    var hasLoader = false;
    GestureTapCallback? onTap;

    for (final message in widget.messages) {
      if (icons.length == 2) break;
      if (kindsAlreadyShown.contains(message.type)) continue;
      kindsAlreadyShown.add(message.type);

      // Actions and messages have separate snapshot streams. A receiver's
      // acknowledgement is conclusive even before the message snapshot catches
      // up, including older pages retained in memory by the chat view.
      final state = messageSendStateFromMessage(
        message,
        receiverAcknowledged: ackedMessageIds.contains(message.messageId),
      );

      final mediaFile = message.mediaId == null
          ? null
          : widget.mediaFiles.firstWhereOrNull(
              (t) => t.mediaId == message.mediaId,
            );

      final color = getMessageColorFromType(message, mediaFile, context);

      Widget icon = const Placeholder();
      textWidget = null;

      switch (state) {
        case MessageSendState.receivedOpened:
          icon = MyIcon(MyIcons.cropSquare, size: 14, color: color);
          if (message.content != null) {
            if (isOneEmoji(message.content!)) {
              icon = Text(
                message.content!,
                style: const TextStyle(fontSize: 12),
              );
            }
          }
          text = context.lang.messageSendState_Received;
          if (message.isWidgetMedia &&
              mediaFile != null &&
              mediaFile.downloadState == DownloadState.downloading) {
            text = context.lang.messageSendState_Loading;
            icon = getLoaderIcon(color);
            hasLoader = true;
          }
          if (widget.canBeReopened) {
            textWidget = Text(
              context.lang.doubleClickToReopen,
              style: const TextStyle(fontSize: 9),
            );
          }
        case MessageSendState.sendOpened:
          icon = MyIcon(MyIcons.sendOutlined, size: 12, color: color);
          text = context.lang.messageSendState_Opened;
        case MessageSendState.received:
          icon = MyIcon(MyIcons.squareRounded, size: 14, color: color);
          text = context.lang.messageSendState_Received;
          if (message.type == MessageType.media.name && mediaFile != null) {
            if (mediaFile.downloadState == DownloadState.pending) {
              text = context.lang.messageSendState_TapToLoad;
            }
            if (mediaFile.downloadState == DownloadState.downloading) {
              text = context.lang.messageSendState_Loading;
              icon = getLoaderIcon(color);
              hasLoader = true;
            }
          }
        case MessageSendState.send:
          icon = MyIcon(
            MyIcons.send,
            size: 12,
            color: color,
          );
          text = ackedMessageIds.contains(message.messageId)
              ? context.lang.messageSendState_Delivered
              : context.lang.messageSendState_Send;
        case MessageSendState.sending:
          icon = getLoaderIcon(color);
          text = context.lang.messageSendState_Sending;

          // With no eligible recipients, preparation ends without an upload.
          // Groups retain their ordinary status; recipient failures stay in
          // message info. Direct failures are rendered below from the action.
          if (mediaFile?.uploadState == UploadState.storedOnly &&
              widget.group?.isDirectChat == false) {
            icon = MyIcon(
              MyIcons.send,
              size: 12,
              color: color,
            );
            text = context.lang.messageSendState_Send;
            break;
          }

          if (mediaFile != null) {
            if (mediaFile.uploadState == UploadState.uploadLimitReached) {
              icon = MyIcon(
                MyIcons.warningAmberOutlined,
                size: 12,
                color: color,
              );

              // Only the free plan has a daily limit, and upgrading lifts it.
              // Paid plans reach this only once their uploads fill the server
              // storage, which frees up as recipients download them.
              final isFreePlan =
                  context.watch<PurchasesProvider>().plan ==
                  SubscriptionPlan.Free;
              textWidget = Text(
                isFreePlan
                    ? context.lang.uploadLimitReached
                    : context.lang.uploadStorageFull,
                style: const TextStyle(fontSize: 9),
              );
              if (isFreePlan) {
                onTap = () => context.push(Routes.settingsSubscription);
              }
            }

            if (mediaFile.uploadState == UploadState.initialized) {
              text = context.lang.inProcess;
            }
            if (mediaFile.uploadState == UploadState.preprocessing) {
              final progress = mediaFile.preProgressingProcess ?? 0;
              if (progress > 0) {
                text = '${context.lang.inProcess} ($progress%)';
              } else {
                text = context.lang.inProcess;
              }
            }
          }

          hasLoader = true;
        case MessageSendState.receiving:
          icon = getLoaderIcon(color);
          text = context.lang.messageSendState_Received;
          hasLoader = true;
      }

      // Only the icon marks a widget media apart; the state text stays the
      // same as for any other media so the two read alike.
      if (message.isWidgetMedia && !hasLoader) {
        icon = MyIcon(MyIcons.widgetsRounded, size: 12, color: color);
      }

      if (message.mediaStored && message.openedAt != null) {
        icon = MyIcon(MyIcons.save, size: 12, color: color);
        text = context.lang.messageStoredInGallery;
      }

      if (mediaFile != null) {
        if (message.mediaReopened) {
          icon = MyIcon(MyIcons.repeatRounded, size: 12, color: color);
          text = context.lang.messageReopened;
        }

        if (mediaFile.downloadState == DownloadState.reuploadRequested) {
          icon = MyIcon(
            MyIcons.historyRounded,
            size: 12,
            color: color,
          );
          textWidget = Text(
            context.lang.retransmissionRequested,
            style: const TextStyle(fontSize: 9),
          );
        }
        if (mediaFile.uploadState == UploadState.fileLimitReached) {
          icon = MyIcon(
            MyIcons.warningAmberOutlined,
            size: 12,
            color: color,
          );

          textWidget = Text(
            context.lang.fileLimitReached,
            style: const TextStyle(fontSize: 9),
          );
          // The warning has no room for the sizes that explain it, so they are
          // one tap away instead.
          final mediaId = mediaFile.mediaId;
          onTap = () => showFileLimitReachedDialog(context, mediaId);
        }
      }

      if (message.isDeletedFromSender) {
        icon = MyIcon(MyIcons.delete, size: 10, color: color);
        text = context.lang.messageWasDeletedShort;
      }

      // Held back by a server sending limit. The message is still queued
      // and retried with a growing delay, so it is not shown as failed.
      if (message.senderId == null &&
          !message.isDeletedFromSender &&
          state == MessageSendState.sending &&
          deferredMessageIds.contains(message.messageId)) {
        icon = MyIcon(MyIcons.schedule, size: 14, color: color);
        text = context.lang.messageSendDeferred;
        textWidget = null;
        onTap = null;
        hasLoader = false;
      }

      if (message.senderId == null &&
          !message.isDeletedFromSender &&
          (failedMessageIds.contains(message.messageId) ||
              (mediaFile?.uploadState == UploadState.preparationFailed &&
                  state == MessageSendState.sending))) {
        icon = MyIcon(
          MyIcons.errorOutline,
          size: 14,
          color: context.color.error,
        );
        // Names no reason if the receiver is unavailable: there is no room for
        // it here, and calling them inactive would be wrong.
        final receiverUnavailable =
            widget.receiverUnavailable ||
            (ChatMessageActionScope.maybeOf(context)?.receiverUnavailable ??
                false);
        text = receiverUnavailable || message.type == MessageType.media.name
            ? context.lang.mediaSendFailed
            : context.lang.messageSendFailedUserInactive;
        textWidget = null;
        onTap = null;
        hasLoader = false;
      }

      if (hasLoader) {
        icons = [icon];
        break;
      }

      if (message.type == MessageType.media.name) {
        icons.insert(0, icon);
      } else {
        icons.add(icon);
      }
    }

    if (!widget.messages.any((t) => t.openedAt == null)) {
      if (widget.lastReaction != null) {
        /// No messages are still open, so check if the reaction is the last message received.
        if (!widget.messages.any(
          (m) => m.createdAt.isAfter(widget.lastReaction!.createdAt),
        )) {
          if (EmojiAnimationComp.animatedIcons.containsKey(
            widget.lastReaction!.emoji,
          )) {
            icons = [
              SizedBox(
                height: 18,
                // Always this small, and it repeats in every chat row that
                // ends with a reaction: cached frames spare the GPU redrawing
                // the vector shapes on every frame.
                child: EmojiAnimationComp(
                  emoji: widget.lastReaction!.emoji,
                  renderCache: RenderCache.raster,
                ),
              ),
            ];
          } else {
            icons = [
              SizedBox(
                height: 18,
                child: Center(
                  child: Text(
                    widget.lastReaction!.emoji,
                    style: const TextStyle(fontSize: 15),
                    strutStyle: const StrutStyle(
                      forceStrutHeight: true,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ];
          }
        }
      }
      if (widget.showDraft &&
          widget.group != null &&
          widget.group!.draftMessage != null &&
          widget.group!.draftMessage != '') {
        icons = [
          MyIcon(
            MyIcons.edit,
            size: 12,
            color: context.color.onSurfaceVariant,
          ),
        ];
        textWidget = MentionNames(
          text: widget.group!.draftMessage!,
          builder: (context, name) => Text(
            '${context.lang.draftMessage}: ${substringBy(resolveMentions(widget.group!.draftMessage!, name), 10)}',
          ),
        );
      }
    }

    if (icons.isEmpty) return Container();

    var icon = icons[0];

    if (icons.length == 2) {
      icon = Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Transform.scale(
            scale: 1.3,
            child: icons[1],
          ),
          icons[0],
        ],
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisAlignment: widget.mainAxisAlignment,
        children: [
          if (widget.iconBackground case final background?)
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(6),
              ),
              child: icon,
            )
          else
            icon,
          const SizedBox(width: 3),
          if (textWidget != null)
            textWidget
          else
            Text(
              text,
              style: const TextStyle(fontSize: 12),
            ),
          const SizedBox(width: 5),
        ],
      ),
    );
  }
}

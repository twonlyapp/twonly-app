import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_design.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/common.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/friendly_message_time.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_send_state_icon.dart';
import 'package:twonly/src/visual/views/memories/components/memory_thumbnail.comp.dart';
import 'package:twonly/src/visual/views/memories/synchronized_viewer.view.dart';

class InChatMediaViewer extends StatefulWidget {
  const InChatMediaViewer({
    required this.message,
    required this.group,
    required this.mediaService,
    required this.color,
    required this.galleryItems,
    required this.canBeReopened,
    required this.reservesStoredPreviewSpace,
    required this.borderRadius,
    required this.info,
    this.useSharedData = false,
    super.key,
  });

  final StoredMessage message;
  final Group group;
  final MediaFileService mediaService;
  final List<MemoryItem> galleryItems;
  final Color color;
  final bool canBeReopened;

  /// Whether the parent reserved the full preview frame for this message.
  /// The status then fills that frame instead of its compact height.
  final bool reservesStoredPreviewSpace;
  final BorderRadius borderRadius;
  final BubbleInfo info;
  final bool useSharedData;

  @override
  State<InChatMediaViewer> createState() => _InChatMediaViewerState();
}

class _InChatMediaViewerState extends State<InChatMediaViewer> {
  bool mirrorVideo = false;
  int? galleryItemIndex;
  StreamSubscription<StoredMessage?>? messageStream;
  late final ValueNotifier<String?> _activeMediaIdNotifier = ValueNotifier(
    widget.message.mediaId,
  );

  @override
  void initState() {
    super.initState();
    loadIndex();
    if (!widget.useSharedData) unawaited(initStream());
  }

  @override
  void didUpdateWidget(InChatMediaViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message.mediaId != oldWidget.message.mediaId) {
      _activeMediaIdNotifier.value = widget.message.mediaId;
    }
    if (_showsSavedMedia !=
            oldWidget.message.showsSavedMedia(
              oldWidget.mediaService.mediaFile,
            ) ||
        widget.galleryItems != oldWidget.galleryItems) {
      galleryItemIndex = null;
      loadIndex();
    }
  }

  bool get _showsSavedMedia =>
      widget.message.showsSavedMedia(widget.mediaService.mediaFile);

  bool loadIndex() {
    if (_showsSavedMedia) {
      final index = widget.galleryItems.indexWhere(
        (x) => x.mediaService.mediaFile.mediaId == (widget.message.mediaId),
      );
      if (index != -1) {
        galleryItemIndex = index;
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    messageStream?.cancel();
    _activeMediaIdNotifier.dispose();
    super.dispose();
  }

  Future<void> initStream() async {
    /// When the image is opened from the chat and then stored the
    /// image is not loaded so this will trigger an initAsync when mediaStored is changed

    /// image is already show
    if (_showsSavedMedia) return;

    final stream = watchRustDatabase(
      (control) => rust_messages.watchMessages(
        input: db_messages.MessageQuery(
          filter: db_messages.MessageFilter.ids,
          ids: {widget.message.messageId}.toList(),
          nowMs: clock.now().millisecondsSinceEpoch,
        ),
        control: control,
      ),
    ).map((rows) => rows.isEmpty ? null : rows.single);
    messageStream = stream.listen((updated) async {
      if (updated != null) {
        if (updated.showsSavedMedia(widget.mediaService.mediaFile)) {
          await messageStream?.cancel();
          if (loadIndex() && mounted) setState(() {});
        }
      }
    });
  }

  Future<void> onTap() async {
    if (galleryItemIndex == null) return;
    _activeMediaIdNotifier.value = widget.message.mediaId;

    await Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 350),
        reverseTransitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (context, animation, secondaryAnimation) {
          return SynchronizedImageViewerScreen(
            galleryItems: widget.galleryItems,
            initialIndex: galleryItemIndex!,
            activeMediaIdNotifier: _activeMediaIdNotifier,
          );
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation,
            child: child,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sendFailed =
        ChatMessageActionScope.maybeOf(
          context,
        )?.failedMessageIds.contains(widget.message.messageId) ??
        false;
    final awaitsStoredPreview =
        widget.reservesStoredPreviewSpace &&
        (!widget.mediaService.imagePreviewAvailable || sendFailed);
    if (sendFailed ||
        widget.message.isWidgetMedia ||
        !_showsSavedMedia ||
        !widget.mediaService.imagePreviewAvailable) {
      final design = ChatDesignTheme.of(context);
      final recolored =
          (widget.message.senderId == null
              ? design.sentBubble
              : design.receivedBubble) !=
          null;
      final status = Row(
        mainAxisSize: awaitsStoredPreview ? MainAxisSize.min : MainAxisSize.max,
        children: [
          MessageSendStateIcon(
            [widget.message],
            [widget.mediaService.mediaFile],
            mainAxisAlignment: widget.message.senderId == null
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            canBeReopened: widget.canBeReopened,
            group: widget.group,
            iconBackground: recolored ? context.color.surface : null,
          ),
          if (widget.info.displayTime || widget.message.modifiedAt != null)
            FriendlyMessageTime(message: widget.message),
        ],
      );
      final content = recolored
          ? DefaultTextStyle.merge(
              style: TextStyle(color: widget.info.textColor),
              child: status,
            )
          : status;
      return Container(
        constraints: awaitsStoredPreview
            ? const BoxConstraints.expand()
            : const BoxConstraints(minHeight: 39),
        decoration: BoxDecoration(
          color: widget.info.color,
          borderRadius: widget.borderRadius,
        ),
        child: Padding(
          padding: widget.info.padding,
          child: awaitsStoredPreview
              ? Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: content),
                )
              : content,
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        border: Border.all(
          color: Colors.transparent,
        ),
        color: Colors.transparent,
        borderRadius: widget.borderRadius,
      ),
      child: galleryItemIndex != null
          ? MemoriesThumbnailComp(
              galleryItem: widget.galleryItems[galleryItemIndex!],
              onTap: onTap,
              activeMediaIdNotifier: _activeMediaIdNotifier,
            )
          : null,
    );
  }
}

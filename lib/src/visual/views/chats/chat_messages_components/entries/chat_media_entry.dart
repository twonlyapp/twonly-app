import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart';
import 'package:twonly/src/services/mediafiles/media_download_policy.dart'
    as received;
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/elements/better_text.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/common.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/in_chat_media_viewer.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_color.dart';
import 'package:twonly/src/visual/views/chats/media_viewer.view.dart';

class ChatMediaEntry extends StatefulWidget {
  const ChatMediaEntry({
    required this.message,
    required this.group,
    required this.galleryItems,
    required this.mediaService,
    required this.borderRadius,
    required this.info,
    this.useSharedData = false,
    super.key,
  });

  final StoredMessage message;
  final Group group;
  final List<MemoryItem> galleryItems;
  final MediaFileService mediaService;
  final BorderRadius borderRadius;
  final BubbleInfo info;
  final bool useSharedData;

  @override
  State<ChatMediaEntry> createState() => _ChatMediaEntryState();
}

class _ChatMediaEntryState extends State<ChatMediaEntry> {
  GlobalKey reopenMediaFile = GlobalKey();
  bool _canBeReopened = false;

  /// Decoded once per message instead of on every rebuild; the buffer only
  /// changes when the message itself does.
  String? _link;

  @override
  void initState() {
    super.initState();
    _decodeAdditionalData();
    unawaited(initAsync());
  }

  @override
  void didUpdateWidget(ChatMediaEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.additionalMessageData !=
        widget.message.additionalMessageData) {
      _decodeAdditionalData();
    }
  }

  void _decodeAdditionalData() {
    final addData = widget.message.additionalMessageData;
    if (addData == null) {
      _link = null;
      return;
    }
    final data = AdditionalMessageData.fromBuffer(addData);
    _link = data.hasLink() ? data.link : null;
  }

  Future<void> initAsync() async {
    if (widget.message.senderId == null ||
        widget.message.mediaStored ||
        widget.message.isWidgetMedia) {
      return;
    }
    if (widget.mediaService.mediaFile.requiresAuthentication ||
        widget.mediaService.mediaFile.displayLimitInMilliseconds != null) {
      return;
    }
    // Async check keeps media discovery off the UI thread.
    // ignore: avoid_slow_async_io
    if (await widget.mediaService.tempPath.exists() && mounted) {
      setState(() {
        _canBeReopened = true;
      });
    }
  }

  /// Only opened media that was not saved can be reopened with a double
  /// tap. Every other bubble must not listen for one: Flutter holds back a
  /// single tap for up to 300 ms while it waits to rule out a double tap,
  /// which delayed opening unopened and saved media by that much.
  bool get _reopensOnDoubleTap =>
      !widget.message.isWidgetMedia &&
      widget.message.openedAt != null &&
      !widget.message.mediaStored;

  Future<void> onDoubleTap() async {
    if (!_reopensOnDoubleTap) return;
    if (widget.mediaService.canBeOpenedAgain &&
        widget.message.senderId != null) {
      try {
        await rust_messages.updateMessages(
          id: widget.message.messageId,
          byMedia: false,
          patch: MessagePatch(
            openedAt: NullableInt(value: databaseNullableSeconds(null)),
          ),
          transaction: currentDatabaseSession(),
        );
      } catch (error, stackTrace) {
        if (isBackgroundCancellation(error)) {
          Log.info('Reopen media deferred until foreground');
        } else {
          Log.error(
            'Could not reopen media',
            error: error,
            stackTrace: stackTrace,
          );
        }
        return;
      }
      // Reopening is local. Queue the advisory update in Rust's durable
      // outbox so an offline recipient cannot prevent it.
      unawaitedRustCall(
        RustApi.sendEncryptedContent(
          contactId: widget.message.senderId!,
          content: EncryptedContent(
            mediaUpdate: EncryptedContent_MediaUpdate(
              type: EncryptedContent_MediaUpdate_Type.REOPENED,
              targetMessageId: widget.message.messageId,
            ),
          ).writeToBuffer(),
          onlySendIfNoReceiptsAreOpen: false,
          onlyReturnEncryptedData: false,
          blocking: false,
        ).then((_) {}),
        'Send media reopen update',
      );
    }
  }

  /// ChatMediaEntry is only used for non-audio media. Reserve the final
  /// preview extent for a stored item, even while its thumbnail metadata is
  /// still catching up, so the row cannot grow underneath the scroll
  /// position. Widget media deliberately remains the compact status bubble.
  ///
  /// `mediaStored` stays set after the memory is deleted: the media row is
  /// kept as expired media without its files, so no preview will ever come.
  /// Such a message shows the compact status bubble. A save that has not
  /// finished yet still has the download or the bytes Rust stores it from.
  bool get _reservesStoredPreviewSpace {
    final media = widget.mediaService.mediaFile;
    if (!widget.message.showsSavedMedia(media) ||
        widget.message.isWidgetMedia) {
      return false;
    }
    if (media.stored || media.hasThumbnail) return true;
    final downloadState = media.downloadState;
    if (downloadState != null && downloadState != DownloadState.ready) {
      return true;
    }
    // Only reached for a save in flight or a deleted memory, both rare.
    return widget.mediaService.tempPath.existsSync() ||
        widget.mediaService.originalPath.existsSync();
  }

  /// Decodes unopened media as the finger goes down, before the tap is
  /// decided and the viewer has read the message from the database.
  void _precacheForViewer() {
    final media = widget.mediaService.mediaFile;
    if (widget.message.isWidgetMedia ||
        widget.message.openedAt != null ||
        media.downloadState != DownloadState.ready ||
        media.requiresAuthentication ||
        (media.type != MediaType.image && media.type != MediaType.gif)) {
      return;
    }
    final file = widget.mediaService.tempPath;
    if (isViewerImageCached(file)) return;
    unawaited(precacheViewerImage(file, source: 'chat media tap'));
  }

  Future<void> onTap() async {
    if (widget.message.isWidgetMedia) return;
    if ((widget.mediaService.mediaFile.downloadState == DownloadState.ready) &&
        widget.message.openedAt == null) {
      if (!mounted) return;
      await Navigator.push(
        context,
        mediaViewerRoute<void>(
          MediaViewerView(widget.group, initialMessage: widget.message),
        ),
      );
    } else if (widget.mediaService.mediaFile.downloadState ==
        DownloadState.pending) {
      unawaitedRustCall(
        received.startDownloadMedia(widget.mediaService.mediaFile, true),
        'Download selected media',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = getMessageColorFromType(
      widget.message,
      widget.mediaService.mediaFile,
      context,
    );

    var imageBorderRadius = widget.borderRadius;
    final reservesStoredPreviewSpace = _reservesStoredPreviewSpace;

    Widget additionalMessageData = Container();

    final link = _link;
    if (link != null &&
        widget.message.showsSavedMedia(widget.mediaService.mediaFile)) {
      imageBorderRadius = widget.borderRadius.copyWith(
        bottomLeft: const Radius.circular(5),
        bottomRight: const Radius.circular(5),
      );

      additionalMessageData = Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        padding: widget.info.padding,
        decoration: BoxDecoration(
          color: widget.info.color,
          borderRadius: widget.borderRadius.copyWith(
            topLeft: const Radius.circular(5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BetterText(text: link, textColor: widget.info.textColor),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: widget.message.senderId == null
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Listener(
          onPointerDown: (_) => _precacheForViewer(),
          child: GestureDetector(
            key: reopenMediaFile,
            onDoubleTap: _reopensOnDoubleTap ? onDoubleTap : null,
            onTap: (widget.message.type == MessageType.media.name)
                ? onTap
                : null,
            child: SizedBox(
              key: ValueKey('chat_media_frame_${widget.message.messageId}'),
              width: (widget.info.minWidth > 150)
                  ? widget.info.minWidth
                  : reservesStoredPreviewSpace
                  ? 150
                  : null,
              height: reservesStoredPreviewSpace ? 271 : null,
              child: Align(
                alignment: Alignment.centerRight,
                child: ClipRRect(
                  borderRadius: imageBorderRadius,
                  child: InChatMediaViewer(
                    message: widget.message,
                    group: widget.group,
                    mediaService: widget.mediaService,
                    color: color,
                    galleryItems: widget.galleryItems,
                    canBeReopened: _canBeReopened,
                    reservesStoredPreviewSpace: reservesStoredPreviewSpace,
                    borderRadius: imageBorderRadius,
                    info: widget.info,
                    useSharedData: widget.useSharedData,
                  ),
                ),
              ),
            ),
          ),
        ),
        additionalMessageData,
      ],
    );
  }
}

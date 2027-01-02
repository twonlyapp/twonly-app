import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart'
    as pb;
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';

/// Whether the long-press menu offers to save [message] in its chat. The
/// user's own media only has to be sent, received media has to be opened:
/// otherwise saving would reveal it without its sender knowing.
bool canSaveInChat(StoredMessage message, MediaFileService? media) {
  if (media == null ||
      message.type != MessageType.media.name ||
      message.mediaStored ||
      message.isDeletedFromSender ||
      message.isStory ||
      message.isWidgetMedia) {
    return false;
  }
  final file = media.mediaFile;
  if (file.type == MediaType.audio ||
      file.requiresAuthentication ||
      file.displayLimitInMilliseconds != null) {
    return false;
  }
  final ready = message.senderId == null
      // Recipients ignore a save for a message they do not have yet.
      ? message.ackByServer != null || message.openedAt != null
      : message.openedAt != null;
  return ready &&
      (file.stored ||
          media.tempPath.existsSync() ||
          media.originalPath.existsSync());
}

/// Keeps [media] and marks [message] as saved for everyone in its chat.
/// Returns false, without telling anyone, when the file is no longer here.
Future<bool> saveInChat(MediaFileService media, StoredMessage message) async {
  // Storing it again would export it to the gallery a second time.
  if (!media.mediaFile.stored) await media.storeMediaFile();
  if (!media.mediaFile.stored) return false;
  await rust_messages.updateMessages(
    id: message.messageId,
    byMedia: false,
    patch: const MessagePatch(mediaStored: true),
    transaction: currentDatabaseSession(),
  );
  await RustApi.sendEncryptedContentToGroup(
    groupId: message.groupId,
    content: pb.EncryptedContent(
      mediaUpdate: pb.EncryptedContent_MediaUpdate(
        type: pb.EncryptedContent_MediaUpdate_Type.STORED,
        targetMessageId: message.messageId,
      ),
    ).writeToBuffer(),
    onlySendIfNoReceiptsAreOpen: false,
  );
  return true;
}

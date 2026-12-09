import 'package:twonly/core/database/app/mediafiles/table.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/utils/database_values.dart';

/// How far one of the user's story items got on its way out.
enum OwnStoryPhase {
  /// The media is being prepared for upload.
  preparing,

  /// The media is being uploaded.
  uploading,

  /// The upload stopped and needs the user: it failed, or a limit was hit.
  failed,

  /// The server has the item; recipients fetch it from there.
  sent,
}

/// The delivery state of one of the user's story items: the upload, and then
/// how many of its recipients received and opened it.
class OwnStoryStatus {
  const OwnStoryStatus({
    required this.phase,
    this.failure,
    this.progress,
    this.recipients = 0,
    this.received = 0,
    this.opened = 0,
  });

  /// Derives the status from the item's media file and, once known, the
  /// people it went to. Without [viewers] only the upload is described.
  factory OwnStoryStatus.of(
    MediaFile mediaFile, [
    List<StoryViewer> viewers = const [],
  ]) {
    final state = mediaFile.uploadState;
    final counts = (
      recipients: viewers.length,
      received: viewers.where((viewer) => viewer.receivedAt != null).length,
      opened: viewers.where((viewer) => viewer.openedAt != null).length,
    );
    // A receipt proves the upload finished even if the upload state has not
    // caught up yet.
    if (counts.received > 0) {
      return OwnStoryStatus(
        phase: OwnStoryPhase.sent,
        recipients: counts.recipients,
        received: counts.received,
        opened: counts.opened,
      );
    }
    switch (state) {
      case UploadState.preparationFailed ||
          UploadState.uploadLimitReached ||
          UploadState.fileLimitReached:
        return OwnStoryStatus(
          phase: OwnStoryPhase.failed,
          failure: state,
          recipients: counts.recipients,
        );
      case UploadState.initialized || UploadState.preprocessing:
        final progress = mediaFile.preProgressingProcess;
        return OwnStoryStatus(
          phase: OwnStoryPhase.preparing,
          progress: progress != null && progress > 0 ? progress : null,
          recipients: counts.recipients,
        );
      case UploadState.uploading || UploadState.backgroundUploadTaskStarted:
        return OwnStoryStatus(
          phase: OwnStoryPhase.uploading,
          recipients: counts.recipients,
        );
      case UploadState.uploaded || UploadState.storedOnly || null:
        return OwnStoryStatus(
          phase: OwnStoryPhase.sent,
          recipients: counts.recipients,
          received: counts.received,
          opened: counts.opened,
        );
    }
  }

  final OwnStoryPhase phase;

  /// Why the upload stopped, while [phase] is [OwnStoryPhase.failed].
  final UploadState? failure;

  /// Percent of the preparation done, when known.
  final int? progress;

  /// How many people the item went to.
  final int recipients;
  final int received;
  final int opened;

  /// Whether the item is still on its way to the server.
  bool get inProgress =>
      phase == OwnStoryPhase.preparing || phase == OwnStoryPhase.uploading;
}

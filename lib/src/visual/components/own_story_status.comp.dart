import 'dart:async';

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';

/// Whether [status] is shown at all. Once the server has the item there is
/// nothing left for the user to wait for; only developers still see how many
/// received it.
bool showOwnStoryStatus(OwnStoryStatus status) =>
    status.phase != OwnStoryPhase.sent || userService.currentUser.isDeveloper;

/// Describes [status] in words, e.g. "Uploading" or "Received by 3 of 5".
String ownStoryStatusText(BuildContext context, OwnStoryStatus status) =>
    switch (status.phase) {
      OwnStoryPhase.preparing =>
        status.progress == null
            ? context.lang.inProcess
            : '${context.lang.inProcess} (${status.progress}%)',
      OwnStoryPhase.uploading => context.lang.storyStatusUploading,
      OwnStoryPhase.failed => switch (status.failure) {
        // Paid plans have no daily limit, only the server storage.
        UploadState.uploadLimitReached =>
          context.watch<PurchasesProvider>().plan == SubscriptionPlan.Free
              ? context.lang.storyStatusUploadLimit
              : context.lang.storyStatusStorageFull,
        UploadState.fileLimitReached => context.lang.storyStatusFileLimit,
        _ => context.lang.mediaSendFailed,
      },
      OwnStoryPhase.sent =>
        status.recipients == 0
            ? context.lang.messageSendState_Send
            : status.received == 0
            ? context.lang.storyStatusSent
            : context.lang.storyStatusReceived(
                status.received,
                status.recipients,
              ),
    };

/// A small icon for [status]: a spinner while it is on its way, a warning
/// once it failed, a paper plane once sent and a check once received.
class OwnStoryStatusIcon extends StatelessWidget {
  const OwnStoryStatusIcon(
    this.status, {
    this.size = 12,
    this.color,
    super.key,
  });

  final OwnStoryStatus status;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? IconTheme.of(context).color;
    return switch (status.phase) {
      OwnStoryPhase.preparing || OwnStoryPhase.uploading => SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
      ),
      OwnStoryPhase.failed => FaIcon(
        FontAwesomeIcons.triangleExclamation,
        size: size,
        color: context.color.error,
      ),
      OwnStoryPhase.sent when status.received == 0 => FaIcon(
        FontAwesomeIcons.paperPlane,
        size: size,
        color: color,
      ),
      OwnStoryPhase.sent => FaIcon(
        FontAwesomeIcons.check,
        size: size,
        color: color,
      ),
    };
  }
}

/// [OwnStoryStatusIcon] followed by [ownStoryStatusText] on one line, cut
/// short where the space runs out.
class OwnStoryStatusLine extends StatelessWidget {
  const OwnStoryStatusLine(this.status, {this.style, super.key});

  final OwnStoryStatus status;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(this.style);
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: OwnStoryStatusIcon(
                status,
                size: (style.fontSize ?? 14) * 0.85,
                color: style.color,
              ),
            ),
          ),
          TextSpan(text: ownStoryStatusText(context, status)),
        ],
      ),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
    );
  }
}

/// Builds with the live status of one of the user's story items: its upload,
/// followed even if [mediaFile] is a snapshot, and how many of its
/// recipients received and opened it.
class OwnStoryStatusBuilder extends StatefulWidget {
  const OwnStoryStatusBuilder({
    required this.mediaFile,
    required this.builder,
    super.key,
  });

  final MediaFile mediaFile;

  /// Also gets the people the item went to.
  final Widget Function(
    BuildContext context,
    OwnStoryStatus status,
    List<StoryViewer> viewers,
  )
  builder;

  @override
  State<OwnStoryStatusBuilder> createState() => _OwnStoryStatusBuilderState();
}

class _OwnStoryStatusBuilderState extends State<OwnStoryStatusBuilder> {
  StreamSubscription<List<StoryViewer>>? _viewersSub;
  StreamSubscription<List<MediaFile>>? _mediaSub;
  List<StoryViewer> _viewers = const [];
  MediaFile? _mediaFile;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(OwnStoryStatusBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mediaFile.mediaId != widget.mediaFile.mediaId) {
      _viewers = const [];
      _mediaFile = null;
      _watch();
    } else if (oldWidget.mediaFile != widget.mediaFile) {
      // A newer snapshot from the parent wins over the one watched here.
      _mediaFile = null;
    }
  }

  void _watch() {
    final mediaId = widget.mediaFile.mediaId;
    unawaited(_mediaSub?.cancel());
    _mediaSub =
        watchRustDatabase(
          (control) => rust_mediafiles
              .watchMediaFiles(
                input: db_mediafiles.MediaQuery(
                  filter: db_mediafiles.MediaFilter.ids,
                  ids: [mediaId],
                ),
                control: control,
              )
              .map(orderedMediaFiles),
        ).listen((files) {
          if (mounted && files.isNotEmpty) {
            setState(() => _mediaFile = files.first);
          }
        });
    unawaited(_viewersSub?.cancel());
    _viewersSub =
        watchRustDatabase(
          (control) => rust_stories
              .watchStoryViewers(
                media: widget.mediaFile.mediaId,
                control: control,
              )
              .map(storyViewers),
        ).listen((viewers) {
          if (mounted) setState(() => _viewers = viewers);
        });
  }

  @override
  void dispose() {
    unawaited(_mediaSub?.cancel());
    unawaited(_viewersSub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    OwnStoryStatus.of(_mediaFile ?? widget.mediaFile, _viewers),
    _viewers,
  );
}

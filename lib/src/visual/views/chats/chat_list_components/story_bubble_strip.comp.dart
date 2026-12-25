import 'dart:async';

import 'package:clock/clock.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/own_story_status.comp.dart';
import 'package:twonly/src/visual/components/story_map_preview.comp.dart';
import 'package:twonly/src/visual/components/story_preview.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

/// A contact and the item their bubble opens: the first unseen one in their
/// active story, or its first item once all of it was seen.
class StoryBubbleItem {
  const StoryBubbleItem({
    required this.story,
    required this.label,
    StoryItem? preview,
  }) : preview = preview ?? story;

  final StoryItem story;

  /// The item the bubble shows: the one it opens, or the contact's newest
  /// once all of their story was seen.
  final StoryItem preview;
  final String label;

  /// Whether the contact's whole story was seen.
  bool get seen => story.seen;
}

/// Groups active story items into one bubble per contact, leaving out the
/// contacts whose story was seen completely unless [includeSeen]. A bubble
/// opens and shows the oldest unseen item; once all were seen it opens the
/// oldest and shows the newest. Contacts with something unseen come first,
/// and within that those with newer activity.
List<StoryBubbleItem> buildStoryBubbleItems({
  required Iterable<StoryItem> stories,
  required String Function(StoryItem story) labelFor,
  bool includeSeen = false,
  DateTime? now,
}) {
  final currentTime = now ?? clock.now();
  final bySender = <int, List<StoryItem>>{};
  for (final story in stories) {
    if ((includeSeen || !story.seen) && story.isActiveAt(currentTime)) {
      bySender.putIfAbsent(story.senderId, () => []).add(story);
    }
  }
  for (final stories in bySender.values) {
    stories.sort((a, b) => a.postedAt.compareTo(b.postedAt));
  }
  StoryItem opens(List<StoryItem> stories) =>
      stories.firstWhere((story) => !story.seen, orElse: () => stories.first);
  final groupedStories = bySender.values.toList()
    ..sort((a, b) {
      final aSeen = opens(a).seen;
      if (aSeen != opens(b).seen) return aSeen ? 1 : -1;
      return b.last.postedAt.compareTo(a.last.postedAt);
    });
  return [
    for (final stories in groupedStories)
      if (opens(stories) case final story)
        StoryBubbleItem(
          story: story,
          preview: story.seen ? stories.last : story,
          label: labelFor(story),
        ),
  ];
}

/// The horizontally scrolling row of stories at the top of the chats.
class StoryBubbleStrip extends StatelessWidget {
  const StoryBubbleStrip({
    required this.items,
    required this.onTap,
    this.ownStory,
    this.ownStoryStatus,
    this.onOwnStoryTap,
    this.onMapTap,
    this.mapPoints = const [],
    super.key,
  });

  final List<StoryBubbleItem> items;
  final ValueChanged<StoryBubbleItem> onTap;

  /// The newest item of the user's own story, shown as already seen right
  /// after the map.
  final OwnStoryItem? ownStory;

  /// An own item still uploading or whose upload failed; null once all of
  /// them are out.
  final OwnStoryStatus? ownStoryStatus;
  final VoidCallback? onOwnStoryTap;
  final VoidCallback? onMapTap;

  /// The located stories' positions shown in the map bubble, newest first.
  final List<LatLng> mapPoints;

  @override
  Widget build(BuildContext context) {
    final ownStory = this.ownStory;
    if (items.isEmpty && onMapTap == null && ownStory == null) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 100,
      child: ListView.separated(
        // Keep this horizontal offset separate from the enclosing chat list.
        key: const PageStorageKey('chat-list-stories'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        itemCount:
            items.length +
            (ownStory == null ? 0 : 1) +
            (onMapTap == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          if (onMapTap != null) {
            if (index == 0) {
              return Semantics(
                button: true,
                label: context.lang.storyMapTitle,
                child: InkWell(
                  key: const ValueKey('story-map-bubble'),
                  onTap: onMapTap,
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 70,
                    child: Column(
                      children: [
                        StoryMapPreview(points: mapPoints, size: 64),
                        const SizedBox(height: 4),
                        Text(
                          context.lang.storyMapTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }
            index--;
          }
          if (ownStory != null) {
            if (index == 0) {
              return Semantics(
                button: true,
                label: context.lang.storyMine,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const ValueKey('own-story-bubble'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: onOwnStoryTap,
                    child: SizedBox(
                      width: 70,
                      child: Column(
                        children: [
                          _StoryBubble(
                            mediaFile: ownStory.mediaFile,
                            postedAt: ownStory.postedAt,
                            expiresAt: ownStory.expiresAt,
                            seen: true,
                            uploading: ownStoryStatus?.inProgress ?? false,
                            failed:
                                ownStoryStatus?.phase == OwnStoryPhase.failed,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            switch (ownStoryStatus) {
                              final status? => ownStoryStatusText(
                                context,
                                status,
                              ),
                              null => context.lang.storyMine,
                            },
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }
            index--;
          }
          final item = items[index];
          return Semantics(
            button: true,
            label: item.label,
            child: Listener(
              // Decodes the story's image while the tap completes and the
              // viewer looks the story up.
              onPointerDown: (_) => _precacheStory(item.story),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey(item.story.senderId),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onTap(item),
                  child: SizedBox(
                    width: 70,
                    child: Column(
                      children: [
                        _StoryBubble(
                          mediaFile: item.preview.mediaFile,
                          postedAt: item.preview.postedAt,
                          expiresAt: item.preview.expiresAt,
                          seen: item.seen,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static void _precacheStory(StoryItem story) {
    final media = story.mediaFile;
    if (media.requiresAuthentication ||
        media.downloadState != DownloadState.ready) {
      return;
    }
    precacheMediaForViewer(MediaFileService(media), source: 'story tap');
  }
}

/// A circular story preview whose ring drains over the story's lifetime,
/// drawn softer once all of it was seen.
class _StoryBubble extends StatefulWidget {
  const _StoryBubble({
    required this.mediaFile,
    required this.postedAt,
    required this.expiresAt,
    required this.seen,
    this.uploading = false,
    this.failed = false,
  });

  final MediaFile mediaFile;
  final DateTime postedAt;
  final DateTime expiresAt;
  final bool seen;

  /// Spins the ring while one of the user's own items uploads.
  final bool uploading;

  /// Marks the ring when one of the user's own items failed to upload.
  final bool failed;

  @override
  State<_StoryBubble> createState() => _StoryBubbleState();
}

class _StoryBubbleState extends State<_StoryBubble> {
  Timer? _progressTimer;

  @override
  void initState() {
    super.initState();
    _progressTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.expiresAt.difference(clock.now());
    final progress =
        (remaining.inMilliseconds /
                widget.expiresAt.difference(widget.postedAt).inMilliseconds)
            .clamp(0.0, 1.0);
    return SizedBox.square(
      dimension: 64,
      child: Stack(
        alignment: Alignment.center,
        children: [
          StoryPreview(
            mediaFile: widget.mediaFile,
            width: 58,
            height: 58,
            circle: true,
            faded: widget.seen,
          ),
          Positioned.fill(
            child: CircularProgressIndicator(
              value: widget.uploading ? null : progress,
              strokeWidth: 1.5,
              strokeCap: StrokeCap.round,
              color: widget.failed
                  ? context.color.error
                  : widget.uploading || !widget.seen
                  ? context.color.primary
                  : context.color.outline,
              backgroundColor: context.color.surfaceContainerHighest,
            ),
          ),
          if (widget.failed)
            Positioned(
              right: 0,
              bottom: 0,
              child: CircleAvatar(
                radius: 9,
                backgroundColor: context.color.surface,
                child: MyIcon(
                  MyIcons.warningAmberOutlined,
                  size: 10,
                  color: context.color.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

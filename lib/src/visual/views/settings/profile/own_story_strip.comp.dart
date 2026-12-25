import 'dart:async';

import 'package:clock/clock.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/own_story_status.comp.dart';
import 'package:twonly/src/visual/components/reactions_builder.comp.dart';
import 'package:twonly/src/visual/components/story_strip.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_expiry_timer.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_viewers.bottom_sheet.dart';

/// The user's story on their profile: every live item with how long ago it
/// was posted and how many have viewed it. Tapping one lists those viewers,
/// from where the item itself can be opened.
/// Nothing is shown while the user has no story.
class OwnStoryStrip extends StatefulWidget {
  const OwnStoryStrip({super.key});

  @override
  State<OwnStoryStrip> createState() => _OwnStoryStripState();
}

class _OwnStoryStripState extends State<OwnStoryStrip> {
  StreamSubscription<List<OwnStoryItem>>? _itemsSub;
  List<OwnStoryItem> _items = [];
  final StoryExpiryTimer _expiry = StoryExpiryTimer();

  @override
  void initState() {
    super.initState();
    _itemsSub =
        (() {
          final cutoff =
              clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/
              1000;
          return watchRustDatabase(
            (control) => rust_stories
                .watchOwnStories(cutoff: cutoff, control: control)
                .map(ownStoryItems),
          );
        })().listen((items) {
          if (!mounted) return;
          setState(() => _items = items);
          _scheduleExpiry();
        });
  }

  @override
  void dispose() {
    _itemsSub?.cancel();
    _expiry.cancel();
    super.dispose();
  }

  List<OwnStoryItem> get _active {
    final now = clock.now();
    return _items.where((item) => item.isActiveAt(now)).toList();
  }

  void _scheduleExpiry() {
    final active = _active..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    final oldest = active.firstOrNull;
    if (oldest == null) {
      _expiry.cancel();
      return;
    }
    _expiry.schedule(
      postedAt: oldest.postedAt,
      expiresAt: oldest.expiresAt,
      now: clock.now(),
      onExpired: () {
        if (!mounted) return;
        setState(() {});
        _scheduleExpiry();
      },
    );
  }

  Future<void> _showViewers(MediaFile mediaFile) async {
    final showAgain = await showStoryViewers(context, mediaFile);
    if (showAgain && mounted) {
      await context.push(Routes.chatsOwnStory, extra: mediaFile.mediaId);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Newest first: the item posted last is the one people see next to the
    // user's name.
    return StoryStrip(
      title: context.lang.storyMine,
      items: [
        for (final item in _active.reversed)
          StoryStripItem(
            mediaFile: item.mediaFile,
            postedAt: item.postedAt,
            viewerCount: item.viewerCount,
            badge: OwnStoryStatusBuilder(
              mediaFile: item.mediaFile,
              builder: (context, status, viewers) => Row(
                children: [
                  if (showOwnStoryStatus(status)) _StatusBadge(status),
                  const Spacer(),
                  // The reactions to the item, like the views below it.
                  ReactionsBuilder(
                    messageIds: [
                      for (final viewer in viewers) viewer.message.messageId,
                    ],
                    builder: (context, reactions) => _ReactionsBadge([
                      for (final reaction in reactions)
                        if (reaction.senderId != null) reaction,
                    ]),
                  ),
                ],
              ),
            ),
          ),
      ],
      onTap: (item) => _showViewers(item.mediaFile),
    );
  }
}

/// How far an item got, small enough for a preview: the upload while it
/// runs, then how many of the recipients received it.
class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.status);

  final OwnStoryStatus status;

  @override
  Widget build(BuildContext context) {
    const color = Colors.white;
    return Semantics(
      label: ownStoryStatusText(context, status),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OwnStoryStatusIcon(status, size: 10, color: color),
            if (status.phase == OwnStoryPhase.sent &&
                status.recipients > 0) ...[
              const SizedBox(width: 4),
              Text(
                '${status.received}/${status.recipients}',
                style: const TextStyle(fontSize: 10, color: color),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The reactions to an item, small enough for a preview: its most used
/// emojis, and how many reactions there are once that says more.
class _ReactionsBadge extends StatelessWidget {
  const _ReactionsBadge(this.reactions);

  final List<StoredReaction> reactions;

  @override
  Widget build(BuildContext context) {
    if (reactions.isEmpty) return const SizedBox.shrink();
    final emojis = reactionEmojisByCount(reactions).take(3).toList();
    return Flexible(
      child: Container(
        key: const ValueKey('story-reactions-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(8),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            reactions.length > emojis.length
                ? '${emojis.join()} ${reactions.length}'
                : emojis.join(),
            style: const TextStyle(fontSize: 11, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

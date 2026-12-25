import 'dart:async';

import 'package:clock/clock.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/own_story_messages.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/views/chats/media_viewer.view.dart';
import 'package:twonly/src/visual/views/memories/memories_map.view.dart';

/// Seen stories remain on the map until their own deadline. The map itself
/// does not open a story or send receipts; the ordinary viewer does that.
List<StoryItem> locatedStories(Iterable<StoryItem> stories, DateTime now) =>
    stories
        .where(
          (story) =>
              story.isActiveAt(now) &&
              !story.message.isDeletedFromSender &&
              storyLocation(story.message) != null,
        )
        .toList()
      ..sort((a, b) => b.postedAt.compareTo(a.postedAt));

/// The user's own story items with the rows they were sent as. Their
/// [StoryItem.senderId] must not be read: the user's own rows have none.
Future<List<StoryItem>> _ownStoryItemsWithMessages(
  List<OwnStoryItem> items,
) async {
  final files = {for (final item in items) item.mediaFile.mediaId: item};
  return [
    for (final message in await ownStoryMessages(items))
      if (files[message.mediaId] case final item?)
        StoryItem(message: message, mediaFile: item.mediaFile),
  ];
}

class StoriesMapView extends StatefulWidget {
  const StoriesMapView({this.initialCameraPosition, super.key});

  final CameraPosition? initialCameraPosition;

  @override
  State<StoriesMapView> createState() => _StoriesMapViewState();
}

class _StoriesMapViewState extends State<StoriesMapView> {
  late final StreamController<List<MemoryItem>> _items;
  StreamSubscription<List<StoryItem>>? _subscription;
  StreamSubscription<List<StoryItem>>? _ownSubscription;
  List<StoryItem> _stories = [];
  List<StoryItem> _ownStories = [];
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    _items = StreamController<List<MemoryItem>>.broadcast(
      onListen: () => scheduleMicrotask(_emit),
    );
    final cutoff =
        clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/ 1000;
    _subscription =
        watchRustDatabase(
          (control) => rust_stories
              .watchReceivedStories(cutoff: cutoff, control: control)
              .map(receivedStoryItems),
        ).listen(
          (stories) {
            _stories = stories;
            _emit();
          },
          onError: (Object error, StackTrace stack) {
            if (!_items.isClosed) _items.addError(error, stack);
          },
        );
    _ownSubscription =
        watchRustDatabase(
          (control) => rust_stories
              .watchOwnStories(cutoff: cutoff, control: control)
              .map(ownStoryItems),
        ).asyncMap(_ownStoryItemsWithMessages).listen(
          (stories) {
            _ownStories = stories;
            _emit();
          },
          // The user's own items are an addition: contacts' stories
          // still show without them.
          onError: (Object error) =>
              Log.warn('Could not load own stories for the map: $error'),
        );
  }

  void _emit() {
    if (!mounted || _items.isClosed) return;
    _expiry?.cancel();
    final now = clock.now();
    final active = locatedStories([..._stories, ..._ownStories], now);
    _items.add([
      for (final story in active)
        MemoryItem(
          mediaService: MediaFileService(story.mediaFile),
          messages: [story.message],
        ),
    ]);
    if (active.isNotEmpty) {
      final next = active
          .map((story) => story.expiresAt)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      _expiry = Timer(next.difference(now), _emit);
    }
  }

  /// The user's own items open in the viewer for their own story, which
  /// shows who viewed them; contacts' items play as one playlist.
  Future<void> _openStories(List<MemoryItem> items, int index) async {
    final mediaId = items[index].mediaService.mediaFile.mediaId;
    if (items[index].messages.first.senderId == null) {
      await context.push(Routes.chatsOwnStory, extra: mediaId);
      return;
    }
    await Navigator.push<void>(
      context,
      mediaViewerRoute(
        MediaViewerView.story(
          StorySource.map(
            [
              for (final item in items)
                if (item.messages.first.senderId != null) item.messages.first,
            ],
            initialMediaId: mediaId,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _expiry?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_ownSubscription?.cancel());
    unawaited(_items.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MemoriesMapView.stories(
    storyItems: _items.stream,
    onOpenStories: _openStories,
    initialCameraPosition: widget.initialCameraPosition,
  );
}

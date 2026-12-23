import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, mapEquals, setEquals;
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SpanStatus;
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/bridge/database/contact_groups.dart'
    as rust_contact_groups;
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/key_verifications.dart'
    as rust_key_verifications;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/bridge/database/reactions.dart' as rust_reactions;
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/core/bridge/database/user_discovery.dart'
    as rust_user_discovery;
import 'package:twonly/core/database/app/contact_groups/table.dart';
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/key_verifications/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/performance_tracking.service.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/chain_refresh.comp.dart';
import 'package:twonly/src/visual/components/connection_status.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart'
    show emptyFlameState;
import 'package:twonly/src/visual/components/floating_header.comp.dart';
import 'package:twonly/src/visual/components/notification_badge.comp.dart';
import 'package:twonly/src/visual/components/spring_press.comp.dart';
import 'package:twonly/src/visual/components/story_preview.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/empty_chat_list.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/group_list_item.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/news_btn.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/story_bubble_strip.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/typing_indicator.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_expiry_timer.dart';
import 'package:twonly/src/visual/views/chats/stories_map.view.dart';
import 'package:twonly/src/visual/views/onboarding/setup/components/finish_setup.comp.dart';

/// Where the home view's pages are, as far as the chat list cares.
enum ChatListPresence {
  /// Another page fills the screen.
  hidden,

  /// The pages slide and part of the list shows.
  sliding,

  /// The home view rests on the list.
  settled,
}

class ChatListView extends StatefulWidget {
  const ChatListView({this.presence, super.key});

  /// Null when the list is always shown. A listenable instead of a field: a
  /// new widget for every change rebuilt the list, and every row in it, on
  /// the first frame of each swipe to it and again when it settled.
  final ValueListenable<ChatListPresence>? presence;

  /// Scrolls the list back to its top, where the chats just sent to move,
  /// such as after sending media. The list is behind the editor then, so
  /// it already rests at the top when it shows again.
  static void scrollToTop() => _scrollToTopRequests.fire();
  static final _ScrollToTopRequests _scrollToTopRequests =
      _ScrollToTopRequests();

  @override
  State<ChatListView> createState() => _ChatListViewState();
}

class _ScrollToTopRequests extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _ChatListViewState extends State<ChatListView>
    with AutomaticKeepAliveClientMixin<ChatListView>, WidgetsBindingObserver {
  bool _watching = false;
  PerformanceTrace? _loadTrace;
  Timer? _loadTimeout;
  final Set<String> _initialSnapshots = {};

  /// While the watches (re)start, results only collect until the main ones
  /// are in, so one rebuild shows them all instead of one rebuild each.
  bool _collecting = false;

  /// Whether a result changed anything while they collected.
  bool _collectedChange = false;
  Timer? _collectTimeout;
  bool _appVisible = true;
  final _flameRefresh = StreamController<void>.broadcast();

  /// Restarts the watches whose query captured the current time, since they
  /// now outlive a stay in the background.
  final _clockRefresh = StreamController<void>.broadcast();
  StreamSubscription<Map<String, FlameState>>? _flamesSub;
  Map<String, FlameState> _flamesByGroup = {};
  Timer? _flameDayTimer;
  final Map<String, Map<String, MediaFile>> _mediaByGroup = {};
  StreamSubscription<List<Group>>? _contactsSub;
  StreamSubscription<List<MediaFile>>? _precacheSub;
  StreamSubscription<List<GroupMember>>? _typingMembersSub;
  StreamSubscription<List<ChatListContact>>? _groupMembersSub;
  StreamSubscription<List<StoredMessage>>? _unopenedMessagesSub;
  StreamSubscription<List<(String, StoredReaction)>>? _reactionsSub;
  StreamSubscription<List<StoredMessage>>? _latestMessagesSub;
  StreamSubscription<List<MediaFile>>? _chatListMediaSub;
  StreamSubscription<Map<String, VerificationStatus>>? _verificationSub;
  StreamSubscription<List<(int, ContactGroup)>>? _contactGroupsSub;
  StreamSubscription<List<(String, ContactGroup)>>? _chatContactGroupsSub;
  StreamSubscription<List<StoryItem>>? _storiesSub;
  StreamSubscription<List<OwnStoryItem>>? _ownStoriesSub;
  StreamSubscription<void>? _alwaysShowStoriesSub;
  final StoryExpiryTimer _ownStoryExpiry = StoryExpiryTimer();
  final StoryExpiryTimer _receivedStoryExpiry = StoryExpiryTimer();
  Timer? _typingUpdateTimer;
  final Set<String> _precachedMediaIds = {};
  List<Group> _groupsNotPinned = [];
  List<Group> _groupsPinned = [];
  List<Group> _groupsArchived = [];
  Set<String> _typingGroupIds = {};

  /// The subset of [_typingGroupIds] where a voice message is being recorded.
  Set<String> _recordingGroupIds = {};
  List<GroupMember> _typingMembers = [];
  Map<String, List<ChatListContact>> _contactsByGroup = {};
  Map<String, List<StoredMessage>> _unopenedMessagesByGroup = {};
  Map<String, StoredReaction> _lastReactionByGroup = {};
  Map<String, StoredMessage> _lastMessageByGroup = {};
  Map<String, MediaFile> _chatListMediaById = {};
  Map<String, VerificationStatus> _verificationByGroup = {};
  Map<int, List<ContactGroup>> _contactGroupsByUser = {};
  Map<String, List<ContactGroup>> _contactGroupsByGroup = {};
  Map<String, List<StoryItem>> _storiesByGroup = {};
  List<OwnStoryItem> _ownStories = [];

  /// Keeps stories that were seen completely in the strip, see Appearance.
  bool _alwaysShowStories = false;

  bool _loading = true;
  bool get _hasOpenGroup =>
      _groupsNotPinned.isNotEmpty ||
      _groupsArchived.isNotEmpty ||
      _groupsPinned.isNotEmpty;

  GlobalKey searchForOtherUsers = GlobalKey();
  bool showFeedbackShortcut = false;

  int _countContactRequest = 0;
  int _countAnnouncedUsers = 0;
  final ValueNotifier<int> _badgeCount = ValueNotifier(0);

  /// Lets the header turn to glass once the list scrolls beneath it.
  final ScrollController _listScroll = ScrollController();
  StreamSubscription<int>? _countContactRequestStream;
  StreamSubscription<int>? _countAnnouncedStream;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appVisible =
        lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.hidden &&
        lifecycle != AppLifecycleState.detached;
    widget.presence?.addListener(_syncWatchActivity);
    ChatListView._scrollToTopRequests.addListener(_scrollToTop);
    _syncWatchActivity();
  }

  void _scrollToTop() {
    if (!_listScroll.hasClients) return;
    _listScroll.jumpTo(_listScroll.position.minScrollExtent);
  }

  @override
  void didUpdateWidget(ChatListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.presence != oldWidget.presence) {
      oldWidget.presence?.removeListener(_syncWatchActivity);
      widget.presence?.addListener(_syncWatchActivity);
      _syncWatchActivity();
    }
  }

  ChatListPresence get _presence =>
      widget.presence?.value ?? ChatListPresence.settled;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final wasWatching = _watching;
      _appVisible = true;
      _syncWatchActivity();
      if (wasWatching && _watching) {
        _flameRefresh.add(null);
        _clockRefresh.add(null);
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // The watches stay subscribed: Rust parks them while the pools are
      // suspended and requeries them as soon as the pools reopen. Restarting
      // all of them on resume showed the old list for a few hundred ms.
      _appVisible = false;
    }
  }

  void _syncWatchActivity() {
    final presence = _presence;
    if (presence == ChatListPresence.hidden && !_loading) {
      _stopWatches();
    } else if (!_watching &&
        _appVisible &&
        (presence == ChatListPresence.settled || _loading)) {
      // Restarting while the list slides in would rerun every summary query
      // and rebuild the list during the swipe, so the last state stays on
      // screen until it settles. A list that never loaded starts right away,
      // even hidden: the home view builds it offscreen shortly after start,
      // so its rows are ready before the first swipe instead of loading and
      // building during it. It stops again once loaded, see _initialSnapshot.
      _startWatches();
    }
  }

  void _startWatches() {
    _initialSnapshots.clear();
    _collecting = true;
    _collectTimeout = Timer(
      const Duration(milliseconds: 400),
      _finishCollecting,
    );
    _loadTrace = PerformanceTracking.start(PerformanceOperation.chatListLoad);
    if (_loadTrace != null) {
      _loadTimeout = Timer(const Duration(seconds: 15), () {
        final trace = _loadTrace;
        _loadTrace = null;
        unawaited(trace?.finish(status: const SpanStatus.deadlineExceeded()));
      });
    }
    PerformanceTracking.withParent(_loadTrace, _subscribeWatches);
  }

  void _initialSnapshot(String name) {
    if (!_watching || !_initialSnapshots.add(name)) return;
    if (_initialSnapshots.length != 5) return;
    _finishCollecting();
    final trace = _loadTrace;
    if (trace != null) {
      _loadTrace = null;
      _loadTimeout?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(trace.finish());
      });
    }
    if (_presence == ChatListPresence.hidden) {
      // Loaded while hidden: the caller still applies its result, the rest
      // waits until the list is shown.
      scheduleMicrotask(_syncWatchActivity);
    }
  }

  void _finishCollecting() {
    _collectTimeout?.cancel();
    _collectTimeout = null;
    if (!_collecting) return;
    _collecting = false;
    // Coming back to the list restarts every watch. When they bring what is
    // already shown, nothing rebuilds: a rebuild of every row cost a dropped
    // frame right after the swipe settled.
    if (mounted && (_collectedChange || _loading)) setState(() {});
    _collectedChange = false;
  }

  /// Applies a watch result that changed something, rebuilding unless
  /// results still collect.
  void _apply(VoidCallback change) {
    if (_collecting) {
      change();
      _collectedChange = true;
    } else {
      setState(change);
    }
  }

  /// Keeps the previous list of every key whose contents are equal, so rows
  /// see by identity what changed. Null when nothing changed at all.
  Map<K, List<V>>? _reuseUnchanged<K, V>(
    Map<K, List<V>> previous,
    Map<K, List<V>> next,
  ) {
    var changed = previous.length != next.length;
    for (final entry in next.entries) {
      final old = previous[entry.key];
      if (old != null && listEquals(old, entry.value)) {
        next[entry.key] = old;
      } else {
        changed = true;
      }
    }
    return changed ? next : null;
  }

  void _subscribeWatches() {
    _watching = true;
    _scheduleFlameDayRefresh();
    _flamesSub =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_groups.watchGroupFlames(control: control),
          ),
          _flameRefresh.stream,
        ).listen((states) {
          if (!mounted || !_watching) return;
          if (mapEquals(_flamesByGroup, states)) return;
          _apply(() => _flamesByGroup = states);
        });
    final stream = watchRustDatabase(
      (control) => rust_groups.watchGroups(
        input: const db_groups.GroupQuery(
          filter: db_groups.GroupFilter.chatList,
        ),
        control: control,
      ),
    );
    _contactsSub = stream.listen((groups) {
      if (!mounted || !_watching) return;
      _initialSnapshot('groups');
      final notPinned = groups.where((x) => !x.pinned && !x.archived).toList();
      final pinned = groups.where((x) => x.pinned && !x.archived).toList();
      final archived = groups.where((x) => x.archived).toList();
      if (!_loading &&
          listEquals(notPinned, _groupsNotPinned) &&
          listEquals(pinned, _groupsPinned) &&
          listEquals(archived, _groupsArchived)) {
        return;
      }
      _apply(() {
        _groupsNotPinned = notPinned;
        _groupsPinned = pinned;
        _groupsArchived = archived;
        _loading = false;
      });
    });

    _countContactRequestStream =
        watchRustDatabase(
          (control) => rust_contacts.watchContactsCount(
            metric: db_contacts.ContactCount.requested,
            control: control,
          ),
        ).listen((update) {
          if (!mounted || !_watching) return;
          _countContactRequest = update;
          _badgeCount.value = _countAnnouncedUsers + _countContactRequest;
        });

    var discoveryThreshold = userService.currentUser.userDiscoveryThreshold;
    _countAnnouncedStream =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_user_discovery.watchDiscoveryCount(
              threshold: userService.currentUser.userDiscoveryThreshold,
              control: control,
            ),
          ),
          userService.onUserUpdated.where((_) {
            final next = userService.currentUser.userDiscoveryThreshold;
            if (next == discoveryThreshold) return false;
            discoveryThreshold = next;
            return true;
          }),
        ).listen((update) {
          if (!mounted || !_watching) return;
          _countAnnouncedUsers = update;
          _badgeCount.value = _countAnnouncedUsers + _countContactRequest;
        });

    _precacheSub =
        watchRustDatabase(
          (control) => rust_messages
              .watchUnopenedMedia(control: control)
              .map(orderedMediaFiles),
        ).listen((
          mediaFiles,
        ) {
          if (!mounted || !_watching) return;
          for (final media in mediaFiles) {
            if (_precachedMediaIds.contains(media.mediaId)) continue;
            final fileService = MediaFileService(media);
            if (!fileService.tempPath.existsSync()) continue;
            _precachedMediaIds.add(media.mediaId);
            unawaited(
              precacheViewerImage(
                fileService.tempPath,
                source: 'chat list',
              ).then((succeeded) {
                if (!succeeded) _precachedMediaIds.remove(media.mediaId);
              }),
            );
          }
        });

    _typingMembersSub =
        watchRustDatabase(
          (control) => rust_groups.watchGroupMembers(
            input: const db_groups.GroupMembersQuery(
              typingOnly: true,
            ),
            control: control,
          ),
        ).listen((
          members,
        ) {
          if (!mounted || !_watching) return;
          _typingMembers = members;
          _updateTypingGroupIds();
        });
    _typingUpdateTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateTypingGroupIds(),
    );
    _groupMembersSub =
        watchRustDatabase(
          (control) => rust_groups.watchChatListContacts(control: control),
        ).listen((rows) {
          if (!mounted || !_watching) return;
          final contactsByGroup = <String, List<ChatListContact>>{};
          for (final row in rows) {
            contactsByGroup.putIfAbsent(row.groupId, () => []).add(row);
          }
          // Typing and chat-open pings re-emit this without a visible change.
          final next = _reuseUnchanged(_contactsByGroup, contactsByGroup);
          _initialSnapshot('contacts');
          if (next == null) return;
          _apply(() => _contactsByGroup = next);
        });
    _unopenedMessagesSub =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_messages.watchMessages(
              input: db_messages.MessageQuery(
                filter: db_messages.MessageFilter.unopened,
                nowMs: clock.now().millisecondsSinceEpoch,
              ),
              control: control,
            ),
          ),
          _clockRefresh.stream,
        ).listen((
          messages,
        ) {
          if (!mounted || !_watching) return;
          final byGroup = <String, List<StoredMessage>>{};
          for (final message in messages) {
            byGroup.putIfAbsent(message.groupId, () => []).add(message);
          }
          _initialSnapshot('unopened');
          final next = _reuseUnchanged(_unopenedMessagesByGroup, byGroup);
          if (next == null) return;
          _apply(() => _unopenedMessagesByGroup = next);
        });
    _reactionsSub =
        watchRustDatabase(
          (control) => rust_reactions
              .watchLatestGroupReactions(control: control)
              .map(
                (rows) => rows
                    .map((row) => (row.groupId, row.reaction))
                    .toList(growable: false),
              ),
        ).listen((
          rows,
        ) {
          if (!mounted || !_watching) return;
          final reactions = {for (final row in rows) row.$1: row.$2};
          if (mapEquals(_lastReactionByGroup, reactions)) return;
          _apply(() => _lastReactionByGroup = reactions);
        });
    _latestMessagesSub =
        restartDatabaseWatch(
          () => watchRustDatabase(
            (control) => rust_messages.watchMessages(
              input: db_messages.MessageQuery(
                filter: db_messages.MessageFilter.latestByGroup,
                nowMs: clock.now().millisecondsSinceEpoch,
              ),
              control: control,
            ),
          ),
          _clockRefresh.stream,
        ).listen((
          messages,
        ) {
          if (!mounted || !_watching) return;
          _initialSnapshot('latest');
          final latest = {
            for (final message in messages) message.groupId: message,
          };
          if (mapEquals(_lastMessageByGroup, latest)) return;
          _apply(() => _lastMessageByGroup = latest);
        });
    _chatListMediaSub =
        watchRustDatabase(
          (control) => rust_mediafiles
              .watchMediaFiles(
                input: const db_mediafiles.MediaQuery(
                  filter: db_mediafiles.MediaFilter.chatList,
                ),
                control: control,
              )
              .map(orderedMediaFiles),
        ).listen(
          (mediaFiles) {
            if (!mounted || !_watching) return;
            _initialSnapshot('media');
            final media = {
              for (final mediaFile in mediaFiles) mediaFile.mediaId: mediaFile,
            };
            if (mapEquals(_chatListMediaById, media)) return;
            _apply(() => _chatListMediaById = media);
          },
        );
    _verificationSub =
        watchRustDatabase(
              (control) => rust_key_verifications.watchGroupsVerification(
                control: control,
              ),
            )
            .map((rows) => {for (final row in rows) row.groupId: row.status})
            .listen((statuses) {
              if (!mounted || !_watching) return;
              if (mapEquals(_verificationByGroup, statuses)) return;
              _apply(() => _verificationByGroup = statuses);
            });
    _contactGroupsSub =
        watchRustDatabase(
          (control) => rust_contact_groups
              .watchContactGroupLabels(forUsers: true, control: control)
              .map((labels) {
                final groups = {
                  for (final group in labels.groups) group.id: group,
                };
                return [
                  for (final member in labels.members)
                    (member.userId!, groups[member.contactGroupId]!),
                ];
              }),
        ).listen((
          rows,
        ) {
          if (!mounted || !_watching) return;
          final contactGroups = <int, List<ContactGroup>>{};
          for (final row in rows) {
            contactGroups.putIfAbsent(row.$1, () => []).add(row.$2);
          }
          final next = _reuseUnchanged(_contactGroupsByUser, contactGroups);
          if (next == null) return;
          _apply(() => _contactGroupsByUser = next);
        });
    _chatContactGroupsSub =
        watchRustDatabase(
          (control) => rust_contact_groups
              .watchContactGroupLabels(forUsers: false, control: control)
              .map((labels) {
                final groups = {
                  for (final group in labels.groups) group.id: group,
                };
                return [
                  for (final member in labels.members)
                    (member.groupId!, groups[member.contactGroupId]!),
                ];
              }),
        ).listen(
          (rows) {
            if (!mounted || !_watching) return;
            final contactGroups = <String, List<ContactGroup>>{};
            for (final row in rows) {
              contactGroups.putIfAbsent(row.$1, () => []).add(row.$2);
            }
            final next = _reuseUnchanged(_contactGroupsByGroup, contactGroups);
            if (next == null) return;
            _apply(() => _contactGroupsByGroup = next);
          },
        );
    _storiesSub =
        restartDatabaseWatch(() {
          final cutoff =
              clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/
              1000;
          return watchRustDatabase(
            (control) => rust_stories
                .watchReceivedStories(cutoff: cutoff, control: control)
                .map(receivedStoryItems),
          );
        }, _clockRefresh.stream).listen((items) {
          if (!mounted || !_watching) return;
          final byGroup = <String, List<StoryItem>>{};
          for (final item in items) {
            byGroup.putIfAbsent(item.message.groupId, () => []).add(item);
          }
          final next = _reuseUnchanged(_storiesByGroup, byGroup);
          if (next != null) _apply(() => _storiesByGroup = next);
          _scheduleReceivedStoryExpiry();
        });
    _alwaysShowStories = userService.currentUser.alwaysShowStories;
    _alwaysShowStoriesSub = userService.onUserUpdated.listen((_) {
      final next = userService.currentUser.alwaysShowStories;
      if (!mounted || !_watching || next == _alwaysShowStories) return;
      setState(() => _alwaysShowStories = next);
    });
    _ownStoriesSub =
        restartDatabaseWatch(() {
          final cutoff =
              clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/
              1000;
          return watchRustDatabase(
            (control) => rust_stories
                .watchOwnStories(cutoff: cutoff, control: control)
                .map(ownStoryItems),
          );
        }, _clockRefresh.stream).listen((items) {
          if (!mounted || !_watching) return;
          if (!listEquals(_ownStories, items)) {
            _apply(() => _ownStories = items);
          }
          _scheduleOwnStoryExpiry();
        });
  }

  List<OwnStoryItem> get _activeOwnStories {
    final now = clock.now();
    return _ownStories.where((item) => item.isActiveAt(now)).toList();
  }

  List<StoryBubbleItem> get _storyBubbles {
    final contactsById = <int, ChatListContact>{
      for (final contacts in _contactsByGroup.values)
        for (final contact in contacts) contact.userId: contact,
    };
    final groupsById = <String, Group>{
      for (final group in [
        ..._groupsPinned,
        ..._groupsNotPinned,
        ..._groupsArchived,
      ])
        group.groupId: group,
    };
    return buildStoryBubbleItems(
      stories: _storiesByGroup.values.expand((items) => items),
      includeSeen: _alwaysShowStories,
      labelFor: (story) => switch (contactsById[story.senderId]) {
        final ChatListContact contact => getChatListContactDisplayName(contact),
        null =>
          groupsById[story.message.groupId]?.groupName ??
              story.senderId.toString(),
      },
    );
  }

  /// What the own story bubble reports: an item still uploading, else one
  /// whose upload failed, newest first. Null once all of them are out.
  static OwnStoryStatus? _pendingOwnStoryStatus(List<OwnStoryItem> items) {
    final statuses = items.reversed
        .map((item) => OwnStoryStatus.of(item.mediaFile))
        .toList();
    return statuses.firstWhereOrNull((status) => status.inProgress) ??
        statuses.firstWhereOrNull(
          (status) => status.phase == OwnStoryPhase.failed,
        );
  }

  /// Puts the avatar back when the oldest own story item runs out.
  void _scheduleOwnStoryExpiry() {
    final active = _activeOwnStories
      ..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    final oldest = active.firstOrNull;
    if (oldest == null) {
      _ownStoryExpiry.cancel();
      return;
    }
    _ownStoryExpiry.schedule(
      postedAt: oldest.postedAt,
      expiresAt: oldest.expiresAt,
      now: clock.now(),
      onExpired: () {
        if (!mounted || !_watching) return;
        setState(() {});
        _scheduleOwnStoryExpiry();
      },
    );
  }

  /// Removes a story bubble at its deadline even if the
  /// database stream is otherwise quiet. Seen items count too, for when
  /// [_alwaysShowStories] keeps them in the strip.
  void _scheduleReceivedStoryExpiry() {
    final now = clock.now();
    final active =
        _storiesByGroup.values
            .expand((items) => items)
            .where((item) => item.isActiveAt(now))
            .toList()
          ..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    final oldest = active.firstOrNull;
    if (oldest == null) {
      _receivedStoryExpiry.cancel();
      return;
    }
    _receivedStoryExpiry.schedule(
      postedAt: oldest.postedAt,
      expiresAt: oldest.expiresAt,
      now: now,
      onExpired: () {
        if (!mounted || !_watching) return;
        setState(() {});
        _scheduleReceivedStoryExpiry();
      },
    );
  }

  /// Labels of a chat: those of the contact for direct chats, those of the
  /// group itself otherwise.
  List<ContactGroup> _contactGroupsFor(Group group) {
    if (!group.isDirectChat) {
      return _contactGroupsByGroup[group.groupId] ?? const [];
    }
    final contacts = _contactsByGroup[group.groupId];
    if (contacts == null || contacts.isEmpty) return const [];
    return _contactGroupsByUser[contacts.first.userId] ?? const [];
  }

  @override
  bool get wantKeepAlive => true;

  void _scheduleFlameDayRefresh() {
    _flameDayTimer?.cancel();
    final now = clock.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _flameDayTimer = Timer(tomorrow.difference(now), () {
      if (!_watching) return;
      _flameRefresh.add(null);
      _scheduleFlameDayRefresh();
    });
  }

  void _stopWatches() {
    if (!_watching) return;
    _watching = false;
    _collectTimeout?.cancel();
    _collectTimeout = null;
    _collecting = false;
    _loadTimeout?.cancel();
    unawaited(_loadTrace?.finish(status: const SpanStatus.cancelled()));
    _loadTrace = null;
    _flamesSub?.cancel();
    _flameDayTimer?.cancel();
    _contactsSub?.cancel();
    _countContactRequestStream?.cancel();
    _countAnnouncedStream?.cancel();
    _precacheSub?.cancel();
    _typingMembersSub?.cancel();
    _typingUpdateTimer?.cancel();
    _groupMembersSub?.cancel();
    _unopenedMessagesSub?.cancel();
    _reactionsSub?.cancel();
    _latestMessagesSub?.cancel();
    _chatListMediaSub?.cancel();
    _verificationSub?.cancel();
    _contactGroupsSub?.cancel();
    _chatContactGroupsSub?.cancel();
    _storiesSub?.cancel();
    _ownStoriesSub?.cancel();
    _alwaysShowStoriesSub?.cancel();
    _ownStoryExpiry.cancel();
    _receivedStoryExpiry.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.presence?.removeListener(_syncWatchActivity);
    ChatListView._scrollToTopRequests.removeListener(_scrollToTop);
    _stopWatches();
    unawaited(_flameRefresh.close());
    unawaited(_clockRefresh.close());
    _badgeCount.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  void _updateTypingGroupIds() {
    if (!mounted || !_watching) return;
    final typingGroupIds = _typingMembers
        .where(isTyping)
        .map((member) => member.groupId)
        .toSet();
    final recordingGroupIds = _typingMembers
        .where(isRecordingAudio)
        .map((member) => member.groupId)
        .toSet();
    if (setEquals(_typingGroupIds, typingGroupIds) &&
        setEquals(_recordingGroupIds, recordingGroupIds)) {
      return;
    }
    setState(() {
      _typingGroupIds = typingGroupIds;
      _recordingGroupIds = recordingGroupIds;
    });
  }

  Map<String, MediaFile> _mediaForGroup(String groupId) {
    final mediaIds = <String>{
      for (final message
          in _unopenedMessagesByGroup[groupId] ?? const <StoredMessage>[])
        if (message.mediaId != null) message.mediaId!,
      if (_lastMessageByGroup[groupId]?.mediaId != null)
        _lastMessageByGroup[groupId]!.mediaId!,
    };
    final mediaFiles = <String, MediaFile>{};
    for (final mediaId in mediaIds) {
      final mediaFile = _chatListMediaById[mediaId];
      if (mediaFile != null) mediaFiles[mediaId] = mediaFile;
    }
    final previous = _mediaByGroup[groupId];
    if (previous != null && mapEquals(previous, mediaFiles)) return previous;
    _mediaByGroup[groupId] = mediaFiles;
    return mediaFiles;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Stays built while inactive, also while the app is hidden: remounting
    // every row on the swipe back from the camera made it stutter and threw
    // away the recorded emoji animation frames.
    final plan = context.select<PurchasesProvider, SubscriptionPlan>(
      (p) => p.plan,
    );
    final storyBubbles = _storyBubbles;
    final activeOwnStories = _activeOwnStories;
    final storyMapPoints = [
      for (final location in [
        ...locatedStories(
          _storiesByGroup.values.expand((stories) => stories),
          clock.now(),
        ).map((story) => storyLocation(story.message)),
        ...activeOwnStories.reversed.map(
          (story) => storyMetadataLocation(story.additionalMessageData),
        ),
      ])
        if (location != null) LatLng(location.latitude, location.longitude),
    ];
    final hasStoryMap = storyMapPoints.isNotEmpty;
    final hasStoryStrip =
        storyBubbles.isNotEmpty || hasStoryMap || activeOwnStories.isNotEmpty;
    // Lets the list move a row to its new index instead of rebuilding every
    // row whose index shifted (a chat jumping to the top, the story strip or
    // the pinned divider appearing). Rebuilt rows decoded their avatars again,
    // which made all of them flicker.
    // The setup reminder comes first, then the stories.
    final firstChatRow = 1 + (hasStoryStrip ? 1 : 0);
    final firstUnpinnedRow =
        firstChatRow +
        _groupsPinned.length +
        (_groupsPinned.isNotEmpty ? 1 : 0);
    final rowByGroupId = <String, int>{
      for (final (i, group) in _groupsPinned.indexed)
        group.groupId: firstChatRow + i,
      for (final (i, group) in _groupsNotPinned.indexed)
        group.groupId: firstUnpinnedRow + i,
    };
    final headerExtent = FloatingHeader.extentOf(context);
    // Clear of the floating header at the top and of the menu bar below.
    final listPadding = EdgeInsets.only(
      top: headerExtent,
      bottom: MediaQuery.paddingOf(context).bottom,
    );
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ChainRefresh(
              edgeOffset: headerExtent,
              onRefresh: () async {
                await RustApi.close();
                await RustApi.connect();
                await Future.delayed(const Duration(seconds: 1));
              },
              child: _loading
                  ? ListView(
                      controller: _listScroll,
                      padding: listPadding,
                      physics: ChainRefresh.physics,
                      children: const [FinishSetupComp()],
                    )
                  : !_hasOpenGroup && !hasStoryStrip
                  ? ListView(
                      controller: _listScroll,
                      padding: listPadding,
                      physics: ChainRefresh.physics,
                      children: const [
                        FinishSetupComp(),
                        EmptyChatListComp(),
                      ],
                    )
                  : ListView.builder(
                      key: const PageStorageKey('chat-list'),
                      controller: _listScroll,
                      physics: ChainRefresh.physics,
                      padding: listPadding,
                      findChildIndexCallback: (key) => key is ValueKey<String>
                          ? rowByGroupId[key.value]
                          : null,
                      itemCount:
                          1 +
                          (hasStoryStrip ? 1 : 0) +
                          _groupsPinned.length +
                          (_groupsPinned.isNotEmpty ? 1 : 0) +
                          _groupsNotPinned.length +
                          (_groupsArchived.isNotEmpty ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return const FinishSetupComp();
                        }
                        index -= 1;
                        if (hasStoryStrip) {
                          if (index == 0) {
                            return StoryBubbleStrip(
                              items: storyBubbles,
                              ownStory: activeOwnStories.lastOrNull,
                              ownStoryStatus: _pendingOwnStoryStatus(
                                activeOwnStories,
                              ),
                              onOwnStoryTap: () =>
                                  context.push(Routes.chatsOwnStory),
                              mapPoints: storyMapPoints,
                              onMapTap: hasStoryMap
                                  ? () => Navigator.push<void>(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => const StoriesMapView(),
                                      ),
                                    )
                                  : null,
                              onTap: (item) => context.push(
                                Routes.chatsStory(item.story.senderId),
                              ),
                            );
                          }
                          index -= 1;
                        }
                        if (index >=
                            _groupsNotPinned.length +
                                _groupsPinned.length +
                                (_groupsPinned.isNotEmpty ? 1 : 0)) {
                          if (_groupsArchived.isEmpty) return Container();
                          return ListTile(
                            title: Text(
                              '${context.lang.archivedChats} (${_groupsArchived.length})',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13),
                            ),
                            onTap: () => context.push(Routes.chatsArchived),
                          );
                        }
                        // Check if the index is for the pinned users
                        if (index < _groupsPinned.length) {
                          final group = _groupsPinned[index];
                          return GroupListItemComp(
                            key: ValueKey(group.groupId),
                            group: group,
                            isTyping: _typingGroupIds.contains(group.groupId),
                            isRecordingAudio: _recordingGroupIds.contains(
                              group.groupId,
                            ),
                            chatContacts:
                                _contactsByGroup[group.groupId] ?? const [],
                            flameState:
                                _flamesByGroup[group.groupId] ??
                                emptyFlameState,
                            unopenedMessages:
                                _unopenedMessagesByGroup[group.groupId] ??
                                const [],
                            lastReaction: _lastReactionByGroup[group.groupId],
                            lastMessage: _lastMessageByGroup[group.groupId],
                            mediaFiles: _mediaForGroup(group.groupId),
                            useSharedSummary: true,
                            verificationStatus:
                                _verificationByGroup[group.groupId],
                            contactGroups: _contactGroupsFor(group),
                            storyItems:
                                _storiesByGroup[group.groupId] ?? const [],
                          );
                        }

                        // If there are pinned users, account for the Divider
                        var adjustedIndex = index - _groupsPinned.length;
                        if (_groupsPinned.isNotEmpty && adjustedIndex == 0) {
                          return const Divider();
                        }

                        // Adjust the index for the contacts list
                        adjustedIndex -= (_groupsPinned.isNotEmpty ? 1 : 0);

                        // Get the contacts that are not pinned
                        final group = _groupsNotPinned.elementAt(
                          adjustedIndex,
                        );
                        return GroupListItemComp(
                          key: ValueKey(group.groupId),
                          group: group,
                          isTyping: _typingGroupIds.contains(group.groupId),
                          isRecordingAudio: _recordingGroupIds.contains(
                            group.groupId,
                          ),
                          chatContacts:
                              _contactsByGroup[group.groupId] ?? const [],
                          flameState:
                              _flamesByGroup[group.groupId] ?? emptyFlameState,
                          unopenedMessages:
                              _unopenedMessagesByGroup[group.groupId] ??
                              const [],
                          lastReaction: _lastReactionByGroup[group.groupId],
                          lastMessage: _lastMessageByGroup[group.groupId],
                          mediaFiles: _mediaForGroup(group.groupId),
                          useSharedSummary: true,
                          verificationStatus:
                              _verificationByGroup[group.groupId],
                          contactGroups: _contactGroupsFor(group),
                          storyItems:
                              _storiesByGroup[group.groupId] ?? const [],
                        );
                      },
                    ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FloatingHeader(
              scroll: _listScroll,
              child: _buildHeaderRow(plan, activeOwnStories.lastOrNull),
            ),
          ),
        ],
      ),
    );
  }

  /// The user's avatar and the app's name on the left, which open their
  /// profile, and the actions on the right, each a round glass button.
  Widget _buildHeaderRow(SubscriptionPlan plan, OwnStoryItem? ownStory) {
    return Row(
      children: [
        _ProfileButton(
          tooltip: context.lang.settingsProfile,
          onTap: () => context.push(Routes.settingsProfile),
          ownStory: ownStory,
        ),
        const SizedBox(width: 10),
        Expanded(child: _buildTitle(plan)),
        const NewsIconButtonComp(),
        const SizedBox(width: FloatingHeader.gap),
        ValueListenableBuilder<int>(
          valueListenable: _badgeCount,
          builder: (context, badgeCount, _) => NotificationBadgeComp(
            backgroundColor: context.color.inverseSurface,
            textColor: context.color.onInverseSurface,
            count: badgeCount.toString(),
            child: GlassIconButton(
              key: searchForOtherUsers,
              filled: badgeCount > 0,
              tooltip: context.lang.addFriendTitle,
              icon: const MyIcon(MyIcons.personAddAlt1Outlined),
              onTap: () => context.push(Routes.chatsAddNewUser),
            ),
          ),
        ),
        const SizedBox(width: FloatingHeader.gap),
        GlassIconButton(
          tooltip: context.lang.settingsTitle,
          icon: const MyIcon(MyIcons.settingsOutlined),
          onTap: () => context.push(Routes.settings),
        ),
      ],
    );
  }

  Widget _buildTitle(SubscriptionPlan plan) {
    return Row(
      children: [
        Flexible(
          child: GestureDetector(
            onTap: () => context.push(Routes.settingsProfile),
            child: const Text(
              'twonly',
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ),
        if (plan != SubscriptionPlan.Free) ...[
          const SizedBox(width: 6),
          GestureDetector(
            onTap: () => context.push(Routes.settingsSubscription),
            child: Container(
              decoration: BoxDecoration(
                color: context.color.primary,
                borderRadius: BorderRadius.circular(15),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(
                plan.name,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: context.color.onPrimary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The user's avatar as a header button of its own, without the glass
/// circle the other buttons have.
class _ProfileButton extends StatelessWidget {
  const _ProfileButton({
    required this.tooltip,
    required this.onTap,
    required this.ownStory,
  });

  final String tooltip;
  final VoidCallback onTap;
  final OwnStoryItem? ownStory;

  @override
  Widget build(BuildContext context) {
    const avatar = 26.0;
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // As tall as the other header buttons, so it is as easy to hit,
        // and only as wide as the avatar, so the title follows right after.
        child: SizedBox(
          width: avatar + 3,
          height: FloatingHeader.controlSize,
          child: Center(
            child: GlassPress(
              // The connection ring hugs the avatar.
              child: SizedBox.square(
                dimension: avatar + 3,
                child: ConnectionStatusComp(
                  child: ClipOval(
                    child: SizedBox.square(
                      dimension: avatar,
                      child: switch (ownStory) {
                        // While the user has a story, it replaces their avatar.
                        final OwnStoryItem story => StoryPreview(
                          mediaFile: story.mediaFile,
                          width: avatar,
                          height: avatar,
                          circle: true,
                        ),
                        null => AvatarIcon(
                          myAvatar: true,
                          fontSize: avatar / 2,
                          color: context.color.onSurface.withAlpha(20),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/bridge/database/reactions.dart' as rust_reactions;
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/core/database/app/contact_groups/table.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/key_verifications/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/services/mediafiles/media_download_policy.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/contact_groups.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/components/muted_icon.comp.dart';
import 'package:twonly/src/visual/components/story_preview.comp.dart';
import 'package:twonly/src/visual/components/verification_badge.comp.dart';
import 'package:twonly/src/visual/context_menu/group.context_menu.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/last_message_time.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/typing_indicator_subtitle.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_send_state_icon.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_expiry_timer.dart';

class GroupListItemComp extends StatefulWidget {
  const GroupListItemComp({
    required this.group,
    this.isTyping,
    this.isRecordingAudio,
    this.contacts,
    this.chatContacts,
    this.flameState,
    this.unopenedMessages,
    this.lastReaction,
    this.lastMessage,
    this.mediaFiles,
    this.useSharedSummary = false,
    this.verificationStatus,
    this.contactGroups = const [],
    this.storyItems,
    super.key,
  });
  final Group group;
  final bool? isTyping;
  final bool? isRecordingAudio;
  final List<Contact>? contacts;
  final List<ChatListContact>? chatContacts;
  final FlameState? flameState;
  final List<StoredMessage>? unopenedMessages;
  final StoredReaction? lastReaction;
  final StoredMessage? lastMessage;
  final Map<String, MediaFile>? mediaFiles;
  final bool useSharedSummary;
  final VerificationStatus? verificationStatus;
  final List<ContactGroup> contactGroups;

  /// The contact's story items in a direct chat. Null subscribes itself.
  final List<StoryItem>? storyItems;

  @override
  State<GroupListItemComp> createState() => _UserListItem();
}

class _UserListItem extends State<GroupListItemComp> {
  StoredMessage? _currentMessage;

  List<StoredMessage> _messagesNotOpened = [];
  StreamSubscription<List<StoredMessage>>? _messagesNotOpenedStream;

  StoredMessage? _lastMessage;
  StoredReaction? _lastReaction;
  StreamSubscription<StoredMessage?>? _lastMessageStream;
  StreamSubscription<StoredReaction?>? _lastReactionStream;
  StreamSubscription<List<MediaFile>>? _lastMediaFilesStream;
  int? _directContactId;
  bool _directContactMuted = false;
  StreamSubscription<List<Contact>>? _directContactStream;
  List<StoryItem> _storyItems = const [];
  StreamSubscription<List<StoryItem>>? _storyItemsStream;
  final StoryExpiryTimer _storyExpiry = StoryExpiryTimer();

  List<StoredMessage> _previewMessages = [];
  final List<MediaFile> _previewMediaFiles = [];
  bool _hasNonOpenedMediaFile = false;
  bool _receiverDeletedAccount = false;
  bool _receiverUnavailable = false;

  @override
  void initState() {
    super.initState();
    _applyContacts();
    _lastReaction = widget.lastReaction;
    _lastMessage = widget.lastMessage;
    _storyItems = widget.storyItems ?? const [];
    _scheduleStoryExpiry();
    _applyMediaFiles();
    if (widget.useSharedSummary) {
      _updateState(widget.lastMessage, widget.unopenedMessages ?? const []);
    }
    initStreams();
  }

  @override
  void didUpdateWidget(GroupListItemComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contacts != oldWidget.contacts ||
        widget.chatContacts != oldWidget.chatContacts) {
      _applyContacts();
    }
    if (widget.lastReaction != oldWidget.lastReaction) {
      _lastReaction = widget.lastReaction;
    }
    if (widget.unopenedMessages != oldWidget.unopenedMessages) {
      _updateState(widget.lastMessage, widget.unopenedMessages ?? const []);
    } else if (widget.lastMessage != oldWidget.lastMessage) {
      _updateState(widget.lastMessage, widget.unopenedMessages ?? const []);
    }
    if (widget.mediaFiles != oldWidget.mediaFiles) _applyMediaFiles();
    if (widget.storyItems != null &&
        widget.storyItems != oldWidget.storyItems) {
      _storyItems = widget.storyItems!;
      _scheduleStoryExpiry();
    }
  }

  void _applyContacts() {
    final shared = widget.chatContacts;
    if (shared != null) {
      _directContactId = widget.group.isDirectChat
          ? shared.firstOrNull?.userId
          : null;
      _directContactMuted =
          widget.group.isDirectChat &&
          (shared.firstOrNull?.notificationsMuted ?? false);
      _receiverDeletedAccount =
          shared.length == 1 && shared.first.accountDeleted;
      _receiverUnavailable =
          widget.group.isDirectChat && (shared.firstOrNull?.banned ?? false);
      return;
    }
    if (widget.contacts == null) return;
    _directContactId = widget.group.isDirectChat
        ? widget.contacts!.firstOrNull?.userId
        : null;
    _directContactMuted =
        widget.group.isDirectChat &&
        (widget.contacts!.firstOrNull?.notificationsMuted ?? false);
    _receiverDeletedAccount =
        widget.contacts!.length == 1 && widget.contacts!.first.accountDeleted;
    _receiverUnavailable =
        widget.group.isDirectChat &&
        (widget.contacts!.firstOrNull?.banned ?? false);
  }

  void _applyMediaFiles() {
    if (widget.mediaFiles == null) return;
    _previewMediaFiles
      ..clear()
      ..addAll(widget.mediaFiles!.values);
  }

  @override
  void dispose() {
    _messagesNotOpenedStream?.cancel();
    _lastReactionStream?.cancel();
    _lastMessageStream?.cancel();
    _lastMediaFilesStream?.cancel();
    _directContactStream?.cancel();
    _storyItemsStream?.cancel();
    _storyExpiry.cancel();
    super.dispose();
  }

  Future<void> initStreams() async {
    if (widget.storyItems == null && widget.group.isDirectChat) {
      _storyItemsStream =
          (() {
            final cutoff =
                clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/
                1000;
            return watchRustDatabase(
              (control) => rust_stories
                  .watchReceivedStories(
                    cutoff: cutoff,
                    group: widget.group.groupId,
                    control: control,
                  )
                  .map(receivedStoryItems),
            );
          })().listen((items) {
            if (!mounted) return;
            setState(() => _storyItems = items);
            _scheduleStoryExpiry();
          });
    }

    if (!widget.useSharedSummary) {
      final lastMsgStream = await Future.value(
        watchRustDatabase(
          (control) => rust_messages.watchMessages(
            input: db_messages.MessageQuery(
              filter: db_messages.MessageFilter.last,
              groupId: widget.group.groupId,
              nowMs: clock.now().millisecondsSinceEpoch,
            ),
            control: control,
          ),
        ).map((rows) => rows.isEmpty ? null : rows.single),
      );
      if (!mounted) return;
      _lastMessageStream = lastMsgStream.listen((update) {
        _updateState(update, _messagesNotOpened);
      });
    }

    if (!widget.useSharedSummary) {
      _lastReactionStream =
          watchRustDatabase(
            (control) => rust_reactions.watchLastReaction(
              group: widget.group.groupId,
              control: control,
            ),
          ).listen((update) {
            if (!mounted) return;
            setState(() {
              _lastReaction = update;
            });
          });
    }

    if (widget.useSharedSummary) {
      _messagesNotOpened = widget.unopenedMessages!;
    } else {
      _messagesNotOpenedStream =
          watchRustDatabase(
            (control) => rust_messages.watchMessages(
              input: db_messages.MessageQuery(
                filter: db_messages.MessageFilter.unopened,
                groupId: widget.group.groupId,
                nowMs: clock.now().millisecondsSinceEpoch,
              ),
              control: control,
            ),
          ).listen((update) {
            _updateState(_lastMessage, update);
          });
    }

    if (!widget.useSharedSummary) {
      _lastMediaFilesStream =
          watchRustDatabase(
            (control) => rust_mediafiles
                .watchMediaFiles(
                  input: db_mediafiles.MediaQuery(
                    filter: db_mediafiles.MediaFilter.group,
                    groupId: widget.group.groupId,
                  ),
                  control: control,
                )
                .map(orderedMediaFiles),
          ).listen((mediaFiles) {
            if (!mounted) return;
            for (final mediaFile in mediaFiles) {
              final index = _previewMediaFiles.indexWhere(
                (t) => t.mediaId == mediaFile.mediaId,
              );
              if (index >= 0) {
                _previewMediaFiles[index] = mediaFile;
              }
            }
            setState(() {});
          });
    }

    if (widget.contacts != null || widget.chatContacts != null) {
      // Contact data is shared by the parent chat list.
    } else if (widget.group.isDirectChat) {
      _directContactStream =
          watchRustDatabase(
                (control) => rust_groups
                    .watchGroupContacts(
                      input: db_groups.GroupMembersQuery(
                        groupId: widget.group.groupId,
                        orderForChats: true,
                      ),
                      control: control,
                    )
                    .map(joinedGroupContacts),
              )
              .map((rows) => rows.map((row) => row.$1).toList(growable: false))
              .listen((contacts) {
                if (!mounted) return;
                if (contacts.isNotEmpty) {
                  setState(() {
                    _directContactId = contacts.first.userId;
                    _directContactMuted = contacts.first.notificationsMuted;
                    _receiverDeletedAccount = contacts.first.accountDeleted;
                    _receiverUnavailable = contacts.first.banned;
                  });
                }
              });
    } else {
      final groupContacts = joinedGroupContacts(
        await watchRustDatabase(
          (control) => rust_groups.watchGroupContacts(
            input: db_groups.GroupMembersQuery(
              groupId: widget.group.groupId,
              orderForChats: true,
            ),
            control: control,
          ),
        ).first,
      ).map((row) => row.$1).toList(growable: false);
      if (!mounted) return;
      if (groupContacts.length == 1) {
        _receiverDeletedAccount = groupContacts.first.accountDeleted;
      }
    }
  }

  void _updateState(
    StoredMessage? newLastMessage,
    List<StoredMessage> newMessagesNotOpened,
  ) {
    if (!mounted) return;
    if (newLastMessage == null) {
      // there are no messages at all
      _currentMessage = null;
      _previewMessages = [];
    } else if (newMessagesNotOpened.isNotEmpty) {
      // Filter for the preview non opened messages. First messages which where
      // send but not yet opened by the other side.
      final receivedMessages = newMessagesNotOpened
          .where((x) => x.senderId != null)
          .toList();

      if (receivedMessages.isNotEmpty) {
        _previewMessages = receivedMessages;
        _currentMessage = receivedMessages.first;
      } else {
        _previewMessages = newMessagesNotOpened;
        _currentMessage = newMessagesNotOpened.first;
      }
    } else {
      // there are no not opened messages show just the last message in the table
      // only shows the last message in case there was no newer messages which
      // already got deleted. This prevents showing that an image got stored 10
      // days ago...
      if (newLastMessage.createdAt.isAfter(
        widget.group.lastMessageExchange.subtract(const Duration(days: 2)),
      )) {
        _currentMessage = newLastMessage;
        _previewMessages = [newLastMessage];
      } else {
        _currentMessage = null;
        _previewMessages = [];
      }
    }

    final msgs = _previewMessages
        .where((x) => x.type == MessageType.media.name && !x.isWidgetMedia)
        .toList();
    if (msgs.isNotEmpty &&
        msgs.first.type == MessageType.media.name &&
        msgs.first.mediaId != null &&
        !msgs.first.isDeletedFromSender &&
        msgs.first.senderId != null &&
        msgs.first.openedAt == null) {
      _hasNonOpenedMediaFile = true;
    } else {
      _hasNonOpenedMediaFile = false;
    }

    _lastMessage = newLastMessage;
    _messagesNotOpened = newMessagesNotOpened;
    setState(() {});

    // Only fetch on first load when a mediaId is not yet cached.
    _fetchMissingMediaFiles();
  }

  /// Fetches any media files referenced by preview messages but not yet in the
  /// local cache. Fire-and-forget; updates state when results arrive.
  Future<void> _fetchMissingMediaFiles() async {
    if (widget.useSharedSummary) return;
    final missing = <MediaFile>[];
    for (final message in _previewMessages) {
      if (message.mediaId != null &&
          !_previewMediaFiles.any((t) => t.mediaId == message.mediaId)) {
        final mediaFile = await rust_mediafiles.getMediaFile(
          id: message.mediaId!,
          transaction: currentDatabaseSession(),
        );
        if (mediaFile != null) {
          missing.add(mediaFile);
        }
      }
    }
    if (missing.isNotEmpty && mounted) {
      setState(() {
        _previewMediaFiles.addAll(missing);
      });
    }
  }

  Future<void> onTap() async {
    if (_currentMessage == null && widget.group.totalMediaCounter == 0) {
      await context.push(
        Routes.chatsCameraSendTo,
        extra: widget.group,
      );
      return;
    }

    if (_hasNonOpenedMediaFile) {
      final message = _previewMessages
          .where(
            (x) =>
                x.type == MessageType.media.name &&
                !x.isWidgetMedia &&
                x.mediaId != null,
          )
          .firstOrNull;
      final mediaFile = message == null
          ? null
          : await rust_mediafiles.getMediaFile(
              id: message.mediaId!,
              transaction: currentDatabaseSession(),
            );
      if (mediaFile != null && mediaFile.type != MediaType.audio) {
        if (mediaFile.downloadState == DownloadState.pending) {
          await startDownloadMedia(mediaFile, true);
          return;
        }
        if (mediaFile.downloadState == DownloadState.ready) {
          if (!mounted) return;
          await context.push(
            Routes.chatsMediaViewer,
            extra: widget.group,
          );
          return;
        }
      }
    }
    if (!mounted) return;
    await context.push(
      Routes.chatsMessages(widget.group.groupId),
      extra: widget.group,
    );
  }

  List<StoryItem> get _activeStoryItems {
    final now = clock.now();
    return _storyItems.where((item) => item.isActiveAt(now)).toList();
  }

  /// Redraws the row when its oldest story item runs out, so the preview
  /// does not outlive the story.
  void _scheduleStoryExpiry() {
    final active = _activeStoryItems
      ..sort((a, b) => a.expiresAt.compareTo(b.expiresAt));
    final oldest = active.firstOrNull;
    if (oldest == null) {
      _storyExpiry.cancel();
      return;
    }
    _storyExpiry.schedule(
      postedAt: oldest.postedAt,
      expiresAt: oldest.expiresAt,
      now: clock.now(),
      onExpired: () {
        if (!mounted) return;
        setState(() {});
        _scheduleStoryExpiry();
      },
    );
  }

  /// While the contact has a story, it stands in for their avatar: the item
  /// that plays first, with the avatar small in its corner. Once all of it
  /// has been seen it is drawn softer.
  Widget _avatar() {
    final avatar = AvatarIcon(
      group: widget.group,
      contacts: widget.contacts,
      chatContacts: widget.chatContacts,
    );
    if (!widget.group.isDirectChat) return avatar;
    final active = _activeStoryItems;
    if (active.isEmpty) return avatar;
    final unseen = active.where((item) => !item.seen);
    final shown = unseen.firstOrNull ?? active.last;
    return StoryPreview(
      mediaFile: shown.mediaFile,
      width: 40,
      height: 40,
      faded: unseen.isEmpty,
      badge: AvatarIcon(
        group: widget.group,
        contacts: widget.contacts,
        chatContacts: widget.chatContacts,
        fontSize: 9,
      ),
    );
  }

  /// A contact's avatar opens their story while they have one, and their
  /// profile otherwise.
  Future<void> _onAvatarTap() async {
    if (!widget.group.isDirectChat) {
      await context.push(Routes.profileGroup(widget.group.groupId));
      return;
    }
    final active = _activeStoryItems;
    if (active.isNotEmpty) {
      await context.push(Routes.chatsStory(active.first.senderId));
      return;
    }
    final contacts = joinedGroupContacts(
      await watchRustDatabase(
        (control) => rust_groups.watchGroupContacts(
          input: db_groups.GroupMembersQuery(
            groupId: widget.group.groupId,
            orderForChats: true,
          ),
          control: control,
        ),
      ).first,
    ).map((row) => row.$1).toList(growable: false);
    if (!mounted || contacts.isEmpty) return;
    await context.push(Routes.profileContact(contacts.first.userId));
  }

  @override
  Widget build(BuildContext context) {
    final muted = widget.group.isDirectChat
        ? _directContactMuted
        : widget.group.notificationsMuted;
    return GroupContextMenu(
      group: widget.group,
      directContactId: _directContactId,
      muted: muted,
      child: ListTile(
        title: LayoutBuilder(
          builder: (context, constraints) {
            // Without labels the name may use the whole row.
            final showBadges = widget.contactGroups.isNotEmpty;
            // The name is capped instead of flexible so the badges get all
            // of the space it does not use, rather than only half the row.
            final nameMaxWidth = showBadges
                ? constraints.maxWidth * 0.6
                : constraints.maxWidth;
            return Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: nameMaxWidth),
                  child: Text(
                    widget.group.groupName,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                const SizedBox(width: 3),
                VerificationBadgeComp(
                  group: widget.group,
                  verificationStatus: widget.verificationStatus,
                  useProvidedStatus: widget.useSharedSummary,
                  showOnlyIfVerified: true,
                  clickable: false,
                  size: 12,
                ),
                if (muted) ...[
                  const SizedBox(width: 4),
                  const MutedIcon(size: 12),
                ],
                if (showBadges) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: ContactGroupBadges(
                      userId: _directContactId,
                      groupId: widget.group.isDirectChat
                          ? null
                          : widget.group.groupId,
                      contactGroups: widget.contactGroups,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        subtitle: _receiverDeletedAccount
            ? Text(context.lang.userDeletedAccount)
            : (_currentMessage == null)
            ? (widget.group.totalMediaCounter == 0)
                  ? Text(context.lang.chatsTapToSend)
                  : Row(
                      children: [
                        LastMessageTimeComp(
                          key: ValueKey(widget.group.groupId),
                          dateTime: widget.group.lastMessageExchange,
                        ),
                        FlameCounterWidget(
                          state: widget.flameState,
                          group: widget.group,
                          prefix: true,
                        ),
                      ],
                    )
            : Row(
                children: [
                  TypingIndicatorSubtitleComp(
                    groupId: widget.group.groupId,
                    isTyping: widget.isTyping,
                    isRecordingAudio: widget.isRecordingAudio,
                  ),
                  MessageSendStateIcon(
                    _previewMessages,
                    _previewMediaFiles,
                    lastReaction: _lastReaction,
                    group: widget.group,
                    showDraft: true,
                    receiverUnavailable: _receiverUnavailable,
                  ),
                  const Text('•'),
                  const SizedBox(width: 5),
                  if (_currentMessage != null)
                    LastMessageTimeComp(
                      key: ValueKey(widget.group.groupId),
                      message: _currentMessage,
                    ),
                  FlameCounterWidget(
                    state: widget.flameState,
                    group: widget.group,
                    prefix: true,
                  ),
                ],
              ),
        leading: GestureDetector(
          onTap: _onAvatarTap,
          child: _avatar(),
        ),
        trailing: (widget.group.leftGroup || _receiverDeletedAccount)
            ? null
            : IconButton(
                onPressed: () {
                  if (_hasNonOpenedMediaFile) {
                    context.push(
                      Routes.chatsMessages(widget.group.groupId),
                      extra: widget.group,
                    );
                  } else {
                    context.push(
                      Routes.chatsCameraSendTo,
                      extra: widget.group,
                    );
                  }
                },
                icon: MyIcon(
                  _hasNonOpenedMediaFile ? MyIcons.chatsFilled : MyIcons.camera,
                  color: context.color.outline.withAlpha(150),
                ),
              ),
        onTap: onTap,
      ),
    );
  }
}

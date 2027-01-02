import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/bridge/database/reactions.dart' as rust_reactions;
import 'package:twonly/core/bridge/database/stickers.dart' as rust_stickers;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/core/database/app/stickers/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/chat_design.model.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/webxdc/webxdc_host.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/mentions.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/scroll_to_item.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_body_safe_area.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_design.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_header.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_identity.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_search_bar.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/animated_new_message.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/blink.component.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/chat_group_action.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/chat_list_entry.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/chat_notification_listener.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/chat_date_chip.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/friendly_message_time.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/game_chat_messages.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/in_chat_group_overview.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_input.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/pending_chat_messages.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/typing_indicator.dart';

/// The longest a page waits for its media, reactions and receipts before it
/// is shown without them.
const _firstDataLimit = Duration(milliseconds: 400);

/// How long the chat has to sit untouched before the game runtime is warmed up.
const _gameWarmUpIdle = Duration(milliseconds: 1500);

class _MessageAnimationState {
  bool hasReceivedFirstBatch = false;
  DateTime? newestKnownAt;
  final HashSet<String> knownMessageIds = HashSet<String>();
  final HashSet<String> animateMessageIds = HashSet<String>();
  final HashSet<String> reportedOpenedMessageIds = HashSet<String>();
}

class _ChatViewData {
  Map<int, Contact> contactsById = {};
  Map<String, MediaFile> mediaFilesById = {};
  List<StoredReaction> reactions = [];
  Map<String, List<StoredReaction>> reactionsByMessageId = {};
  Set<String> ackedMessageIds = {};
  List<MessageAction> sendFailures = const [];
  Set<String> failedMessageIds = {};
  Set<String> deferredMessageIds = {};

  List<ChatItem> chatItems = [];
  List<StoredMessage> allMessages = [];
  List<StoredMessage> latestMessages = [];
  List<StoredMessage> olderMessages = [];
  Map<String, StoredMessage> messagesById = {};
  List<GroupHistory> groupActions = [];
  List<MemoryItem> galleryItems = [];
  Set<String> galleryMessageIds = {};
  Set<String> watchedMessageIds = {};
  Set<String> watchedMediaIds = {};
  Set<int> watchedContactIds = {};
  DateTime? watchedGroupActionsSince;
}

class _ChatSubscriptions {
  StreamSubscription<Group?>? group;
  StreamSubscription<List<StoredMessage>>? messages;
  StreamSubscription<List<StoredMessage>>? olderMessages;
  StreamSubscription<List<GroupHistory>>? groupActions;
  StreamSubscription<List<Contact>>? contacts;
  StreamSubscription<List<MediaFile>>? media;
  StreamSubscription<List<StoredReaction>>? reactions;
  StreamSubscription<List<MessageAction>>? messageActions;

  Future<void> cancelAll() async {
    final pending = <Future<void>>[
      if (group != null) group!.cancel(),
      if (messages != null) messages!.cancel(),
      if (olderMessages != null) olderMessages!.cancel(),
      if (groupActions != null) groupActions!.cancel(),
      if (contacts != null) contacts!.cancel(),
      if (media != null) media!.cancel(),
      if (reactions != null) reactions!.cancel(),
      if (messageActions != null) messageActions!.cancel(),
    ];
    group = null;
    messages = null;
    olderMessages = null;
    groupActions = null;
    contacts = null;
    media = null;
    reactions = null;
    messageActions = null;
    await Future.wait(pending);
  }
}

class ChatMessagesView extends StatefulWidget {
  const ChatMessagesView(this.groupId, {this.initialGroup, super.key});

  final String groupId;

  /// Handed over by the caller when it already holds the row, so the first
  /// frame can draw the real chat instead of waiting for the group stream.
  final Group? initialGroup;

  @override
  State<ChatMessagesView> createState() => _ChatMessagesViewState();
}

class _ChatMessagesViewState extends State<ChatMessagesView> {
  static const _messagePageSize = 100;

  final _animationState = _MessageAnimationState();
  final _subscriptions = _ChatSubscriptions();
  final _data = _ChatViewData();
  final _pendingMessages = PendingChatMessages();
  final ValueNotifier<int> _messageDataVersion = ValueNotifier(0);

  int _chatLoadGeneration = 0;
  bool _loadingMessages = true;
  bool _chatLoadFailed = false;
  bool _conversationUnavailable = false;
  Group? _group;
  List<Contact> _groupContacts = [];
  StoredMessage? quotesMessage;
  GlobalKey verifyShieldKey = GlobalKey();
  FocusNode? textFieldFocus;
  final ItemScrollController itemScrollController = ItemScrollController();
  final ItemPositionsListener itemPositionsListener =
      ItemPositionsListener.create();
  int? focusedScrollItem;
  bool _receiverDeletedAccount = false;
  ChatInputPanel _inputPanel = ChatInputPanel.none;

  /// Whether the header is the search field, see [ChatSearchBar].
  bool _searching = false;
  Future<void>? _olderMessagesLoad;
  bool _hasMoreMessages = true;

  /// Raised when the older pages are dropped, so a page still being read for
  /// them is not added afterwards.
  int _olderPagesGeneration = 0;
  int _loadedMessagesRevision = 0;

  Timer? _nextTypingIndicator;

  Timer? _gameWarmUp;
  DateTime _lastPointerAt = DateTime(0);

  /// Set by the composer while it is announcing that the user is typing.
  final ValueNotifier<bool> _composing = ValueNotifier(false);

  /// How much of the message list's bottom the floating composer covers.
  final ValueNotifier<double> _composerInset = ValueNotifier(0);

  /// How far the contact overview at the top of the list has scrolled up
  /// under the header: 0 while it shows in full, 1 once it is gone. The
  /// header's name pill grows in as the overview shrinks away.
  final ValueNotifier<double> _headerCollapse = ValueNotifier(1);

  /// The header's height, status bar included, as last laid out.
  double _headerExtent = 0;

  /// The overview's spots for the chat's avatar and name, which travel from
  /// there into the header as it scrolls away.
  final ChatIdentityAnchors _identityAnchors = ChatIdentityAnchors();

  /// Ticks whenever the overview may have moved, so the avatar and name
  /// follow it in the same frame.
  final ValueNotifier<int> _identityRepaint = ValueNotifier(0);

  /// Height of the message list's viewport, to turn the composer's inset
  /// into a scroll alignment.
  double _listViewportHeight = 0;

  late final AppLifecycleListener _lifecycleListener;
  bool _routeWasCurrent = false;

  @override
  void initState() {
    super.initState();
    _group = widget.initialGroup;
    textFieldFocus = FocusNode();
    itemPositionsListener.itemPositions.addListener(_loadOlderWhenNeeded);
    itemPositionsListener.itemPositions.addListener(_updateHeaderCollapse);
    // Registered after the app-level observer, which clears
    // AppState.isAppInBackground on resume before this runs.
    _lifecycleListener = AppLifecycleListener(
      onResume: _reportVisibleMessagesOpened,
    );
    unawaited(initStreams());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depending on the route makes this run again whenever isCurrent flips,
    // for example when the media viewer or a settings page is popped.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (isCurrent && !_routeWasCurrent) {
      _reportVisibleMessagesOpened();
      _announceChatIsBack();
    }
    _routeWasCurrent = isCurrent;
  }

  /// A webxdc app that covered this chat announced that it was closed. Being
  /// back here is said right away, so the indicator does not go out until the
  /// next ping.
  void _announceChatIsBack() {
    // Not running yet while the chat opens, which announces itself.
    if (_nextTypingIndicator == null ||
        _composing.value ||
        !userService.currentUser.typingIndicators) {
      return;
    }
    unawaitedRustCall(
      RustApi.sendTyping(groupId: widget.groupId, isTyping: false),
      'sendTyping',
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _chatLoadGeneration++;
    _loadedMessagesRevision++;
    unawaited(_subscriptions.cancelAll());
    _messageDataVersion.dispose();
    itemPositionsListener.itemPositions.removeListener(_loadOlderWhenNeeded);
    itemPositionsListener.itemPositions.removeListener(
      _updateHeaderCollapse,
    );
    _nextTypingIndicator?.cancel();
    _gameWarmUp?.cancel();
    _composing.dispose();
    _composerInset.dispose();
    _headerCollapse.dispose();
    _identityRepaint.dispose();
    if (userService.currentUser.typingIndicators) {
      unawaitedRustCall(
        RustApi.sendChatClosed(groupId: widget.groupId),
        'sendChatClosed',
      );
    }
    try {
      textFieldFocus?.dispose();
      // ignore: empty_catches
    } catch (e) {}
    super.dispose();
  }

  bool _isViewActive() {
    if (!mounted || _conversationUnavailable) return false;
    return !AppState.isAppInBackground &&
        (ModalRoute.of(context)?.isCurrent ?? false);
  }

  void _notifyMessageDataChanged() {
    _messageDataVersion.value++;
  }

  void _sendMessage({
    required String text,
    String? quoteMessageId,
    LocalSticker? sticker,
  }) {
    final message = _pendingMessages.add(
      groupId: widget.groupId,
      text: text,
      quoteMessageId: quoteMessageId,
      additionalMessageData: sticker == null
          ? null
          : StickerService.encodeAdditional(sticker),
    );
    _animationState.animateMessageIds.add(message.messageId);
    setState(() => quotesMessage = null);
    _showPendingMessages();
    unawaited(_persistOutgoingMessage(message, sticker));
    // Once the message is laid out, bring it into view, wherever the list
    // was scrolled to.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNewest());
  }

  /// Scrolls to the very bottom of the list, so the newest message rests
  /// just above the floating composer.
  ///
  /// Sending asks for this twice, once when the message shows and once when
  /// it is stored. A second request while one runs is folded into it, as
  /// overlapping scrolls cancel each other halfway.
  Future<void> _scrollToNewest() async {
    if (_scrollingToNewest) {
      _scrollToNewestAgain = true;
      return;
    }
    _scrollingToNewest = true;
    try {
      do {
        _scrollToNewestAgain = false;
        if (!mounted || !itemScrollController.isAttached) return;
        final touchedBefore = _lastPointerAt;
        // Glides down when the bottom is near. From further up it jumps:
        // the list's long scroll can stop short of its target. The glide
        // aims at the scroll extent's end, padding included, rather than at
        // an item: a message or the typing indicator that grows in at the
        // bottom meanwhile moves that end, so it glides on, briefly, until
        // it rests there.
        final position = _listPosition;
        if (position != null &&
            position.hasContentDimensions &&
            position.pixels - position.minScrollExtent <=
                position.viewportDimension * 1.5) {
          for (var i = 0; i < 3; i++) {
            if ((position.pixels - position.minScrollExtent).abs() < 0.5) {
              break;
            }
            await position.animateTo(
              position.minScrollExtent,
              duration: Duration(milliseconds: i == 0 ? 350 : 150),
              curve: Curves.easeOutCubic,
            );
            // The user took hold of the list meanwhile.
            if (!mounted || _lastPointerAt != touchedBefore) return;
          }
        }
        if (!mounted || !itemScrollController.isAttached) return;
        // Settles on the bottom itself, padding included. Anchored there,
        // the list also follows the composer as it grows or shrinks, for
        // example when a quote is added.
        itemScrollController.jumpTo(index: 0);
      } while (_scrollToNewestAgain);
    } finally {
      _scrollingToNewest = false;
    }
  }

  bool _scrollingToNewest = false;
  bool _scrollToNewestAgain = false;

  /// The key of an item's widget in the message list. The list finds the
  /// item by it after messages were added below it, so its widget is kept,
  /// with its state, instead of built anew at its new index.
  static Key _chatItemKey(ChatItem item) {
    if (item.isMessage) return Key('blink_${item.message!.messageId}');
    if (item.isGroupAction) return Key(item.groupAction!.groupHistoryId);
    final date = item.date!;
    return Key('date_${date.year}-${date.month}-${date.day}');
  }

  static Key _overviewKey(Group group) => Key('overview_${group.groupId}');

  List<ChatItem>? _indexedChatItems;
  Map<Key, int> _listIndexByKey = const {};

  /// The list index of the item whose widget has [key], see [_chatItemKey].
  /// Index 0 is the typing indicator, the chat's items follow from 1 and
  /// the group overview ends the list.
  int? _listIndexOf(Key key, Group group) {
    final items = _data.chatItems;
    if (key == _overviewKey(group)) return items.length + 1;
    if (!identical(items, _indexedChatItems)) {
      _indexedChatItems = items;
      _listIndexByKey = {
        for (var i = 0; i < items.length; i++) _chatItemKey(items[i]): i + 1,
      };
    }
    return _listIndexByKey[key];
  }

  /// A context inside the message list's scrollable, taken from its
  /// notifications: the list does not hand out its scroll position, and
  /// swaps it for another after a long scroll.
  BuildContext? _listScrollContext;

  ScrollPosition? get _listPosition {
    final context = _listScrollContext;
    if (context == null || !context.mounted) return null;
    return Scrollable.maybeOf(context)?.position;
  }

  void _trackListScrollable(int depth, ScrollMetrics metrics, BuildContext? c) {
    if (depth == 0 && metrics.axis == Axis.vertical && c != null) {
      _listScrollContext = c;
    }
  }

  /// Whether something new at the bottom, a received message or the typing
  /// indicator, should pull the list down to it: only while the user is at
  /// the newest messages and not holding or moving the list themselves.
  bool get _mayFollowNewest =>
      _isAtNewestMessages &&
      clock.now().difference(_lastPointerAt) > const Duration(seconds: 1);

  void _followNewest() {
    if (_mayFollowNewest) {
      unawaited(_scrollToNewest());
    } else {
      _holdReadingPosition(_readingPosition());
    }
  }

  /// The message the user reads, while they read further up and leave the
  /// list at rest: its id, its index in the list and where its leading edge
  /// is in the viewport.
  /// Null at the bottom, where what is added may push the messages up, and
  /// while the list moves, as anchoring it would stop a fling.
  (String, int, double)? _readingPosition() {
    final position = _listPosition;
    if (_scrollingToNewest ||
        !itemScrollController.isAttached ||
        position == null ||
        !position.hasContentDimensions ||
        position.pixels - position.minScrollExtent <= 1 ||
        position.isScrollingNotifier.value) {
      return null;
    }
    ItemPosition? best;
    var bestFullyVisible = false;
    for (final item in itemPositionsListener.itemPositions.value) {
      final i = item.index - 1;
      if (i < 0 || i >= _data.chatItems.length) continue;
      if (!_data.chatItems[i].isMessage) continue;
      if (item.itemTrailingEdge <= 0 || item.itemLeadingEdge >= 1) continue;
      final fullyVisible =
          item.itemLeadingEdge >= 0 && item.itemTrailingEdge <= 1;
      if (best == null ||
          (fullyVisible && !bestFullyVisible) ||
          (fullyVisible == bestFullyVisible && item.index < best.index)) {
        best = item;
        bestFullyVisible = fullyVisible;
      }
    }
    if (best == null) return null;
    return (
      _data.chatItems[best.index - 1].message!.messageId,
      best.index,
      best.itemLeadingEdge,
    );
  }

  /// Keeps the message of [reading] where it is on screen. With [ifMoved],
  /// only when items were added below it and changed its index.
  ///
  /// The list lays out from an anchor item, the newest one at first, so
  /// whatever is added or grows below the messages in view pushes them up.
  /// Anchored on the message being read instead, the list puts additions
  /// below it, out of sight. Done in the same frame as the change, so
  /// nothing moves in between.
  void _holdReadingPosition(
    (String, int, double)? reading, {
    bool ifMoved = false,
  }) {
    if (reading == null || !itemScrollController.isAttached) return;
    final (messageId, index, leadingEdge) = reading;
    final i = _data.chatItems.indexWhere(
      (item) => item.isMessage && item.message!.messageId == messageId,
    );
    if (i == -1 || (ifMoved && i + 1 == index)) return;
    itemScrollController.jumpTo(index: i + 1, alignment: leadingEdge);
  }

  /// Whether one of the newest few items is on screen, as the list is laid
  /// out before new messages are added. Index 0 is the typing indicator,
  /// the chat's items follow from 1.
  bool get _isAtNewestMessages => itemPositionsListener.itemPositions.value.any(
    (position) =>
        position.index <= 3 &&
        position.itemTrailingEdge > 0 &&
        position.itemLeadingEdge < 1,
  );

  void _showPendingMessages() {
    final messages = _pendingMessages.merge([
      ..._data.olderMessages,
      ..._data.latestMessages,
    ]);
    _data.allMessages = messages;
    _data.messagesById = {
      for (final message in messages) message.messageId: message,
    };
    // setMessages publishes synchronously; it does not wait for database work.
    unawaited(setMessages(messages, _data.groupActions));
  }

  Future<void> _persistOutgoingMessage(
    StoredMessage message,
    LocalSticker? sticker,
  ) async {
    try {
      await RustApi.insertAndSendText(
        groupId: message.groupId,
        text: message.content!,
        quoteMessageId: message.quotesMessageId,
        additionalMessageData: message.additionalMessageData,
        messageId: message.messageId,
        timestampMs: message.createdAt.millisecondsSinceEpoch,
      );
    } catch (error, stackTrace) {
      Log.error(
        'Could not persist outgoing message',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted || !_pendingMessages.remove(message.messageId)) return;
      _showPendingMessages();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.lang.errorInternalError),
          action: SnackBarAction(
            label: context.lang.manualVerificationRetry,
            onPressed: () {
              if (!mounted) return;
              _pendingMessages.track(message);
              _showPendingMessages();
              unawaited(_persistOutgoingMessage(message, sticker));
            },
          ),
        ),
      );
      return;
    }
    // A completed bridge call does not mean the database stream has emitted.
    // Keep the bubble until the corresponding stored row replaces it.
    if (sticker != null) {
      unawaitedRustCall(
        rust_stickers.recordStickerUse(
          hash: sticker.contentHash,
          transaction: currentDatabaseSession(),
        ),
        'recordStickerUse',
      );
    }
  }

  void _chatLoadingFailed(Object error, [StackTrace? stackTrace]) {
    Log.error(
      'Could not load conversation ${widget.groupId}',
      error: error,
      stackTrace: stackTrace,
    );
    if (!mounted) return;
    setState(() {
      _chatLoadFailed = true;
      _loadingMessages = false;
    });
  }

  Future<void> _retryChatLoading() async {
    _chatLoadGeneration++;
    _loadedMessagesRevision++;
    setState(() {
      _chatLoadFailed = false;
      _loadingMessages = _data.allMessages.isEmpty;
    });
    _nextTypingIndicator?.cancel();
    await _subscriptions.cancelAll();
    if (mounted) await initStreams();
  }

  Widget _chatLoadError() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.lang.errorInternalError),
        TextButton.icon(
          onPressed: _retryChatLoading,
          icon: const MyIcon(MyIcons.refresh),
          label: Text(context.lang.manualVerificationRetry),
        ),
      ],
    ),
  );

  Future<void> initStreams() async {
    final generation = ++_chatLoadGeneration;
    try {
      await _initStreams(generation);
    } catch (error, stackTrace) {
      if (mounted && generation == _chatLoadGeneration) {
        _chatLoadingFailed(error, stackTrace);
      }
    }
  }

  Future<void> _initStreams(int generation) async {
    bool active() => mounted && generation == _chatLoadGeneration;
    void failed(Object error, [StackTrace? stackTrace]) {
      if (active()) _chatLoadingFailed(error, stackTrace);
    }

    final groupStream = watchRustDatabase(
      (control) => rust_groups.watchGroups(
        input: db_groups.GroupQuery(
          filter: db_groups.GroupFilter.id,
          groupId: widget.groupId,
        ),
        control: control,
      ),
    ).map((rows) => rows.isEmpty ? null : rows.single);
    _subscriptions.group = groupStream.listen((newGroup) {
      if (!active()) return;
      if (newGroup == null) {
        // Contact removal can delete this row while another route covers
        // the chat. An absent row is a valid snapshot, not a failed query.
        setState(() {
          _group = null;
          _conversationUnavailable = true;
        });
        return;
      }
      // The first answer usually repeats the row the chat list handed over,
      // and redrawing the whole chat for it lands right in the open animation.
      if (newGroup == _group) return;
      setState(() {
        _group = newGroup;
        _conversationUnavailable = false;
      });
    }, onError: failed);

    final msgStream = await Future.value(
      watchRustDatabase(
        (control) => rust_messages.watchMessages(
          input: db_messages.MessageQuery(
            filter: db_messages.MessageFilter.page,
            groupId: widget.groupId,
            nowMs: clock.now().millisecondsSinceEpoch,
          ),
          control: control,
        ),
      ),
    );
    if (!active()) return;
    _subscriptions.messages = msgStream.listen((update) async {
      if (!active()) return;
      _keepOlderPagesConnected(update);
      _data.latestMessages = update;
      if (_data.olderMessages.isEmpty) {
        _hasMoreMessages = update.length == _messagePageSize;
      }
      try {
        await _applyLoadedMessages(reportOpened: true);
        if (!active()) return;
        _animationState.hasReceivedFirstBatch = true;
        setState(() {
          _loadingMessages = false;
          _chatLoadFailed = false;
        });
      } catch (error, stackTrace) {
        failed(error, stackTrace);
      }
    }, onError: failed);
    // A retry cancelled this watch but keeps the pages already loaded.
    _watchOlderMessages();

    final groupContacts = joinedGroupContacts(
      await watchRustDatabase(
        (control) => rust_groups.watchGroupContacts(
          input: db_groups.GroupMembersQuery(
            groupId: widget.groupId,
            orderForChats: true,
          ),
          control: control,
        ),
      ).first,
    ).map((row) => row.$1).toList(growable: false);
    if (!active()) return;
    if (mounted) {
      setState(() {
        _groupContacts = groupContacts;
        _receiverDeletedAccount =
            groupContacts.length == 1 && groupContacts.first.accountDeleted;
      });
      _watchRelevantContacts();
    }

    if (userService.currentUser.typingIndicators) {
      unawaitedRustCall(
        RustApi.sendTyping(groupId: widget.groupId, isTyping: false),
        'sendTyping',
      );
      _nextTypingIndicator = Timer.periodic(chatOpenPingInterval, (_) {
        // A typing announcement refreshes the contact's chat-open state as
        // well, so pinging while the composer is active would spend a second
        // message only to clear the typing flag that composer just set.
        if (_isViewActive() && !_composing.value) {
          unawaitedRustCall(
            RustApi.sendTyping(groupId: widget.groupId, isTyping: false),
            'sendTyping',
          );
        }
      });
    }
  }

  Future<void> _applyLoadedMessages({required bool reportOpened}) async {
    final revision = ++_loadedMessagesRevision;
    // Game cards on older pages can change player, position or disappear.
    // Refresh them too, and discard cached automatic text from older snapshots.
    final olderGameMessageIds = _data.olderMessages
        .where(
          (message) =>
              message.type == MessageType.webxdcApp.name ||
              gameAnnouncementInstance(message) != null,
        )
        .map((message) => message.messageId)
        .toSet();
    if (olderGameMessageIds.isNotEmpty) {
      final current = await watchRustDatabase(
        (control) => rust_messages.watchMessages(
          input: db_messages.MessageQuery(
            filter: db_messages.MessageFilter.ids,
            ids: olderGameMessageIds.toList(),
            nowMs: clock.now().millisecondsSinceEpoch,
          ),
          control: control,
        ),
      ).first;
      if (!mounted || revision != _loadedMessagesRevision) return;
      _data.olderMessages = [
        ..._data.olderMessages.where(
          (message) => !olderGameMessageIds.contains(message.messageId),
        ),
        ...current,
      ];
    }
    final byId = <String, StoredMessage>{
      for (final message in _data.olderMessages) message.messageId: message,
      for (final message in _data.latestMessages) message.messageId: message,
    };
    final loadedMessages = byId.values.toList()
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.messageId.compareTo(b.messageId);
      });

    // The media, reaction and receipt watches start right away and run side by
    // side; waiting for one before starting the next made every chat open pay
    // for three database round trips in a row.
    final firstBatch = !_animationState.hasReceivedFirstBatch;
    final ready = _watchLoadedMessageData(loadedMessages);

    // A media row must know its type before it is exposed to the list. Without
    // it, stored media first renders as an empty bubble and then grows to the
    // preview height when the media watch emits. That changes the extent of
    // rows around the active scroll position and makes the positioned list
    // jump, especially while another page is being appended.
    final mediaMissing = loadedMessages.any(
      (message) =>
          message.mediaId != null &&
          !_data.mediaFilesById.containsKey(message.mediaId),
    );
    // Reactions and receipts change a row's height and its ticks. On the
    // first page they are worth a short wait, so the chat appears complete
    // instead of shifting under the reader a moment later.
    final waitFor = [
      if (mediaMissing) ready.media.timeout(_firstDataLimit, onTimeout: () {}),
      if (firstBatch) ready.rest.timeout(_firstDataLimit, onTimeout: () {}),
    ];
    if (waitFor.isNotEmpty) await Future.wait(waitFor);
    if (!mounted || revision != _loadedMessagesRevision) return;

    // Merge after the wait: a send may have added a pending bubble while the
    // watches were answering. A stored row with the same ID wins immediately.
    final visibleMessages = _pendingMessages.merge(loadedMessages);
    _data.allMessages = visibleMessages;
    _data.messagesById = {
      for (final message in visibleMessages) message.messageId: message,
    };
    _watchGroupActionsForLoadedRange();
    _watchRelevantContacts();
    await setMessages(
      visibleMessages,
      _data.groupActions,
      reportOpened: reportOpened,
    );
  }

  void _watchGroupActionsForLoadedRange() {
    final since = _data.allMessages.firstOrNull?.createdAt;
    if (_subscriptions.groupActions != null &&
        _data.watchedGroupActionsSince == since) {
      return;
    }
    _data.watchedGroupActionsSince = since;
    unawaited(_subscriptions.groupActions?.cancel());
    _subscriptions.groupActions =
        watchRustDatabase(
          (control) => rust_groups.watchGroupHistory(
            group: widget.groupId,
            since: since == null ? null : since.millisecondsSinceEpoch ~/ 1000,
            control: control,
          ),
        ).listen((actions) async {
          _data.groupActions = actions;
          _watchRelevantContacts();
          await setMessages(_data.allMessages, actions);
        });
  }

  void _updateHeaderCollapse() {
    final viewport = _listViewportHeight;
    // The overview is the list's last item, once the messages are loaded.
    final overviewIndex = _data.chatItems.length + 1;
    final overview = _loadingMessages || viewport <= 0
        ? null
        : itemPositionsListener.itemPositions.value.firstWhereOrNull(
            (position) => position.index == overviewIndex,
          );
    // Also catches moves without a scroll, such as a new message pushing
    // the overview up.
    _identityRepaint.value++;
    if (overview == null) {
      _headerCollapse.value = 1;
      return;
    }
    // The list is reversed: the trailing edge is the overview's top.
    final top = viewport * (1 - overview.itemTrailingEdge);
    // Where the name sits in the overview, below its avatar.
    final nameBottom = top + InChatGroupOverview.nameBottom;
    _headerCollapse.value =
        ((_headerExtent + _collapseRange - nameBottom) / _collapseRange).clamp(
          0.0,
          1.0,
        );
  }

  /// How far the overview's name travels while the header takes over.
  static const _collapseRange = 110.0;

  void _loadOlderWhenNeeded() {
    if (_olderMessagesLoad != null || !_hasMoreMessages) return;
    final positions = itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    final oldestVisibleIndex = positions
        .map((position) => position.index)
        .reduce((a, b) => a > b ? a : b);
    if (oldestVisibleIndex >= _data.chatItems.length - 10) {
      unawaited(_loadOlderMessages());
    }
  }

  Future<void> _loadOlderMessages() async {
    if (_olderMessagesLoad case final pending?) return pending;
    if (!_hasMoreMessages) return;
    final load = _performLoadOlderMessages();
    _olderMessagesLoad = load;
    try {
      await load;
    } finally {
      _olderMessagesLoad = null;
    }
  }

  Future<void> _performLoadOlderMessages() async {
    // Not taken from the messages on screen: those still show the previous
    // pages while an update is being applied.
    final loaded = [..._data.olderMessages, ..._data.latestMessages];
    if (loaded.isEmpty) return;
    final oldestMessage = loaded.reduce((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      if (byTime != 0) return byTime < 0 ? a : b;
      return a.messageId.compareTo(b.messageId) < 0 ? a : b;
    });
    final generation = _olderPagesGeneration;
    final older = await rust_messages.listMessages(
      input: db_messages.MessageQuery(
        filter: db_messages.MessageFilter.page,
        groupId: widget.groupId,
        before: oldestMessage.createdAt.millisecondsSinceEpoch ~/ 1000,
        beforeMessageId: oldestMessage.messageId,
        nowMs: clock.now().millisecondsSinceEpoch,
      ),
      transaction: currentDatabaseSession(),
    );
    if (!mounted || generation != _olderPagesGeneration) return;
    _hasMoreMessages = older.length == _messagePageSize;
    _data.olderMessages = [...older, ..._data.olderMessages];
    _watchOlderMessages();
    await _applyLoadedMessages(reportOpened: true);
  }

  /// The newest page always holds the same number of messages, so every new one
  /// pushes the oldest out of it. Once older pages are loaded above it, that
  /// message would be on neither and leave a hole in the chat.
  void _keepOlderPagesConnected(List<StoredMessage> update) {
    // Without older pages the next one is read from the end of this one.
    if (_data.olderMessages.isEmpty && _olderMessagesLoad == null) return;
    final previous = _data.latestMessages;
    if (previous.isEmpty || update.length < _messagePageSize) return;

    final updateIds = {for (final message in update) message.messageId};
    if (!previous.any((message) => updateIds.contains(message.messageId))) {
      // More than a whole page arrived at once, and what lies between was
      // never read. Start over from the newest page; scrolling up reads the
      // rest without a hole.
      _olderPagesGeneration++;
      _data.olderMessages = [];
      _watchOlderMessages();
      return;
    }

    final oldest = update.first;
    final known = {
      for (final message in _data.olderMessages) message.messageId,
    };
    // A message that was deleted instead of pushed out leaves again with the
    // first answer of the watch.
    final pushedOut = previous.where((message) {
      final byTime = message.createdAt.compareTo(oldest.createdAt);
      final isOlder =
          byTime < 0 ||
          (byTime == 0 && message.messageId.compareTo(oldest.messageId) < 0);
      return isOlder && !known.contains(message.messageId);
    }).toList();
    if (pushedOut.isEmpty) return;
    _data.olderMessages = [..._data.olderMessages, ...pushedOut];
    _watchOlderMessages();
  }

  /// Keeps the pages loaded by scrolling up current. The message watch only
  /// covers the newest page, so without this a message deleted further up
  /// stayed on screen until the chat was opened again.
  void _watchOlderMessages() {
    unawaited(_subscriptions.olderMessages?.cancel());
    _subscriptions.olderMessages = null;
    final ids = _data.olderMessages
        .map((message) => message.messageId)
        .toList();
    if (ids.isEmpty) return;
    _subscriptions.olderMessages =
        watchRustDatabase(
          (control) => rust_messages.watchMessages(
            input: db_messages.MessageQuery(
              filter: db_messages.MessageFilter.ids,
              ids: ids,
              nowMs: clock.now().millisecondsSinceEpoch,
            ),
            control: control,
          ),
        ).listen((current) async {
          if (!mounted) return;
          // The first answer usually repeats the page that was just loaded.
          if (setEquals(current.toSet(), _data.olderMessages.toSet())) return;
          _data.olderMessages = current;
          await _applyLoadedMessages(reportOpened: true);
        });
  }

  /// Restarts the watches that depend on which messages are loaded. The
  /// futures complete with the first answer of the new media watch and of the
  /// reaction and receipt watches; both are already complete when nothing had
  /// to be restarted.
  ({Future<void> media, Future<void> rest}) _watchLoadedMessageData(
    List<StoredMessage> messages,
  ) {
    final messageIds = messages
        .map((message) => message.messageId)
        .where((messageId) => !_pendingMessages.contains(messageId))
        .toSet();
    final mediaIds = messages
        .map((message) => message.mediaId)
        .whereType<String>()
        .toSet();
    if (setEquals(_data.watchedMessageIds, messageIds) &&
        setEquals(_data.watchedMediaIds, mediaIds)) {
      return (media: Future.value(), rest: Future.value());
    }
    _data.watchedMessageIds = messageIds;
    _data.watchedMediaIds = mediaIds;

    unawaited(_subscriptions.media?.cancel());
    unawaited(_subscriptions.reactions?.cancel());
    unawaited(_subscriptions.messageActions?.cancel());

    final mediaReady = Completer<void>();
    final reactionsReady = Completer<void>();
    final actionsReady = Completer<void>();
    void done(Completer<void> completer) {
      if (!completer.isCompleted) completer.complete();
    }

    _subscriptions.media =
        watchRustDatabase(
          (control) => rust_mediafiles
              .watchMediaFiles(
                input: db_mediafiles.MediaQuery(
                  filter: db_mediafiles.MediaFilter.ids,
                  ids: mediaIds.toList(),
                ),
                control: control,
              )
              .map(orderedMediaFiles),
        ).listen((
          mediaFiles,
        ) {
          if (!mounted) return;
          final byId = {
            for (final mediaFile in mediaFiles) mediaFile.mediaId: mediaFile,
          };
          // Any change to media_files re-runs this watch. Most of them are
          // about other chats and must not redraw this one.
          if (mapEquals(byId, _data.mediaFilesById)) return done(mediaReady);
          _data.mediaFilesById = byId;
          done(mediaReady);
          _updateGalleryItems(force: true);
          // Publish the media map and matching gallery snapshot together. A
          // single database emission must not rebuild the entire message list
          // once with stale gallery data and immediately again with fresh data.
          _notifyMessageDataChanged();
        });
    _subscriptions.reactions =
        watchRustDatabase(
          (control) => rust_reactions.watchReactions(
            messages: messageIds.toList(),
            control: control,
          ),
        ).listen((reactions) {
          if (!mounted) return;
          if (listEquals(reactions, _data.reactions)) {
            return done(reactionsReady);
          }
          _data.reactions = reactions;
          final byMessage = <String, List<StoredReaction>>{};
          for (final reaction in reactions) {
            byMessage.putIfAbsent(reaction.messageId, () => []).add(reaction);
          }
          _data.reactionsByMessageId = byMessage;
          done(reactionsReady);
          _notifyMessageDataChanged();
        });
    _subscriptions.messageActions =
        watchRustDatabase(
          (control) => rust_messages.watchDeliveryActions(
            ids: messageIds.toList(),
            control: control,
          ),
        ).listen((actions) {
          if (!mounted) return;
          final acked = actions
              .where((action) => action.type == MessageActionType.ackByUserAt)
              .map((action) => action.messageId)
              .toSet();
          _data.sendFailures = actions
              .where((action) => action.type == MessageActionType.sendFailed)
              .toList();
          final failed = _failedMessageIds();
          final deferred = actions
              .where((action) => action.type == MessageActionType.sendDeferred)
              .map((action) => action.messageId)
              .toSet();
          if (setEquals(acked, _data.ackedMessageIds) &&
              setEquals(failed, _data.failedMessageIds) &&
              setEquals(deferred, _data.deferredMessageIds)) {
            return done(actionsReady);
          }
          _data.ackedMessageIds = acked;
          _data.failedMessageIds = failed;
          _data.deferredMessageIds = deferred;
          done(actionsReady);
          _notifyMessageDataChanged();
        });
    return (
      media: mediaReady.future,
      rest: Future.wait([
        reactionsReady.future,
        actionsReady.future,
      ]).then((_) {}),
    );
  }

  /// One unavailable member must not make every message to a group look failed:
  /// the others got it, and the message info names who did not.
  Set<String> _failedMessageIds() {
    final direct = _group?.isDirectChat ?? true;
    return _data.sendFailures
        .where(
          (action) =>
              direct ||
              !(_data.contactsById[action.contactId]?.banned ?? false),
        )
        .map((action) => action.messageId)
        .toSet();
  }

  void _watchRelevantContacts() {
    final contactIds = <int>{
      ..._groupContacts.map((contact) => contact.userId),
      ..._data.allMessages.map((message) => message.senderId).whereType<int>(),
      ..._data.groupActions
          .expand((action) => [action.contactId, action.affectedContactId])
          .whereType<int>(),
      ..._referencedContactIds(),
    };
    // Every page, group action and pending bubble lands here. An extra row in
    // the map is harmless, while a fresh watch re-reads every contact and
    // redraws the list, so only restart it when a needed contact is missing.
    if (_data.watchedContactIds.containsAll(contactIds) &&
        (_subscriptions.contacts != null || contactIds.isEmpty)) {
      return;
    }
    _data.watchedContactIds = contactIds;
    unawaited(_subscriptions.contacts?.cancel());
    _subscriptions.contacts =
        watchRustDatabase(
          (control) => rust_contacts.watchContacts(
            input: db_contacts.ContactQuery(
              filter: db_contacts.ContactFilter.ids,
              ids: Int64List.fromList(contactIds.toList()),
            ),
            control: control,
          ),
        ).listen(
          (contacts) {
            if (!mounted) return;
            final byId = {
              for (final contact in contacts) contact.userId: contact,
            };
            if (mapEquals(byId, _data.contactsById)) return;
            _data
              ..contactsById = byId
              ..failedMessageIds = _failedMessageIds();
            _notifyMessageDataChanged();
          },
        );
  }

  Iterable<int> _referencedContactIds() sync* {
    for (final message in _data.allMessages) {
      yield* parseMentions(
        message.content ?? '',
      ).map((part) => part.userId).nonNulls;
      final bytes = message.additionalMessageData;
      if (bytes == null) continue;
      try {
        final data = AdditionalMessageData.fromBuffer(bytes);
        if (data.hasAskAboutUserId()) yield data.askAboutUserId.toInt();
        for (final contact in data.contacts) {
          yield contact.userId.toInt();
        }
      } catch (_) {
        // Invalid additional data is handled by the corresponding bubble.
      }
    }
  }

  Future<void> setMessages(
    List<StoredMessage> newMessages,
    List<GroupHistory> groupActions, {
    bool reportOpened = false,
  }) async {
    final newestKnownAt = _animationState.newestKnownAt;

    // Only a new message at the end of the chat pulls the list back down:
    // always one the user sent, a received one only while the user is at the
    // newest messages, so reading further up is not interrupted. Deciding
    // this from the newest known message alone would scroll on every
    // unrelated update as well: reactions, media state, group actions and
    // every page of older messages run through here too, and each of them
    // would yank the reader back to the bottom.
    final lastMessage = newMessages.lastOrNull;
    final scrollToNewMessage =
        _animationState.hasReceivedFirstBatch &&
        lastMessage != null &&
        !_animationState.knownMessageIds.contains(
          messageActivityId(lastMessage),
        ) &&
        (lastMessage.senderId == null || _mayFollowNewest);

    for (final msg in newMessages) {
      // Only messages appended after the newest one already loaded are new to
      // the user. Messages fetched by scrolling up are older and must not
      // animate, no matter who sent them.
      if (_animationState.hasReceivedFirstBatch &&
          msg.senderId != null &&
          newestKnownAt != null &&
          msg.createdAt.isAfter(newestKnownAt) &&
          !_animationState.knownMessageIds.contains(messageActivityId(msg))) {
        _animationState.animateMessageIds.add(msg.messageId);
      }
      _animationState.knownMessageIds.add(messageActivityId(msg));
      final currentNewest = _animationState.newestKnownAt;
      if (currentNewest == null || msg.createdAt.isAfter(currentNewest)) {
        _animationState.newestKnownAt = msg.createdAt;
      }
    }

    final chatItems = <ChatItem>[];
    final storedMediaFiles = <StoredMessage>[];
    final oldestLoadedAt = newMessages.firstOrNull?.createdAt;
    final visibleGroupActions = oldestLoadedAt == null
        ? groupActions
        : groupActions
              .where((action) => !action.actionAt.isBefore(oldestLoadedAt))
              .toList();

    DateTime? lastDate;

    var groupHistoryIndex = 0;

    for (final msg in newMessages) {
      if (groupHistoryIndex < visibleGroupActions.length) {
        for (
          ;
          groupHistoryIndex < visibleGroupActions.length;
          groupHistoryIndex++
        ) {
          if (msg.createdAt.isAfter(
            visibleGroupActions[groupHistoryIndex].actionAt,
          )) {
            chatItems.add(
              ChatItem.groupAction(visibleGroupActions[groupHistoryIndex]),
            );
            // groupHistoryIndex++;
          } else {
            break;
          }
        }
      }
      if (msg.type == MessageType.media.name &&
          msg.showsSavedMedia(_data.mediaFilesById[msg.mediaId])) {
        storedMediaFiles.add(msg);
      }

      if (lastDate == null ||
          msg.createdAt.day != lastDate.day ||
          msg.createdAt.month != lastDate.month ||
          msg.createdAt.year != lastDate.year) {
        chatItems.add(ChatItem.date(msg.createdAt));
        lastDate = msg.createdAt;
      }
      chatItems.add(ChatItem.message(msg));
    }
    if (groupHistoryIndex < visibleGroupActions.length) {
      for (var i = groupHistoryIndex; i < visibleGroupActions.length; i++) {
        chatItems.add(ChatItem.groupAction(visibleGroupActions[i]));
      }
    }

    if (reportOpened) _reportVisibleMessagesOpened(newMessages);

    if (!mounted) return;
    final reading = scrollToNewMessage ? null : _readingPosition();
    _data.chatItems = chatItems.reversed.toList();
    _updateGalleryItems(messages: storedMediaFiles);
    _notifyMessageDataChanged();
    // Older messages loaded at the top, reactions and the like leave the
    // message in its place anyway.
    _holdReadingPosition(reading, ifMoved: true);
    _warmUpGamesWhenIdle(newMessages);

    if (scrollToNewMessage) {
      // The same scroll as on sending, which keeps the newest message
      // above the floating composer instead of at the screen's edge.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_scrollToNewest()),
      );
    }
  }

  /// A chat showing a game is where one gets opened, usually seconds later, so
  /// the game runtime is started ahead of time. On Android that loads Chromium
  /// on the platform thread, which Flutter's UI thread shares: the first
  /// warm-up in a process froze the opening chat for up to a second. It now
  /// waits until the chat is open and has not been touched for a moment. A
  /// tap on a game card warms up on its own anyway.
  void _warmUpGamesWhenIdle(List<StoredMessage> messages) {
    if (_gameWarmUp != null) return;
    if (!messages.any((m) => m.type == MessageType.webxdcApp.name)) return;
    void attempt() {
      _gameWarmUp = Timer(_gameWarmUpIdle, () {
        if (!mounted) return;
        if (!_isViewActive() ||
            clock.now().difference(_lastPointerAt) < _gameWarmUpIdle) {
          attempt();
          return;
        }
        unawaited(WebxdcHost.warmUp());
      });
    }

    attempt();
  }

  /// Reports every loaded text message from a contact that is still unopened,
  /// but only while the user can actually see this chat. Database watches
  /// emit only when their result changes, so a snapshot that arrived while
  /// the view was not active (a notification tap lands before the app is
  /// resumed, or a route sat on top) is not delivered again; resuming and
  /// regaining the top of the stack therefore call this as well.
  void _reportVisibleMessagesOpened([List<StoredMessage>? messages]) {
    if (!_isViewActive()) return;
    final openedMessages = <int, List<String>>{};
    for (final msg in messages ?? _data.allMessages) {
      final senderId = msg.senderId;
      if (msg.type == MessageType.media.name ||
          senderId == null ||
          msg.openedAt != null) {
        continue;
      }
      final id = messageActivityId(msg);
      if (_animationState.reportedOpenedMessageIds.contains(id)) continue;
      openedMessages.putIfAbsent(senderId, () => []).add(id);
    }
    for (final entry in openedMessages.entries) {
      _animationState.reportedOpenedMessageIds.addAll(entry.value);
      unawaited(_reportMessagesOpened(entry.key, entry.value));
    }
  }

  Future<void> _reportMessagesOpened(
    int contactId,
    List<String> messageIds,
  ) async {
    // Cancel once immediately for an already visible alert, and once after the
    // durable outbox update to close the small race with a native push worker.
    await NativeNotificationService.cancelNotifications(messageIds);
    try {
      await RustApi.notifyMessagesOpened(
        contactId: contactId,
        messageIds: messageIds,
      );
    } finally {
      await NativeNotificationService.cancelNotifications(messageIds);
    }
  }

  void _updateGalleryItems({
    List<StoredMessage>? messages,
    bool force = false,
  }) {
    final storedMediaMessages =
        messages ??
        _data.allMessages
            .where(
              (message) =>
                  message.type == MessageType.media.name &&
                  message.showsSavedMedia(
                    _data.mediaFilesById[message.mediaId],
                  ),
            )
            .toList();
    final messageIds = storedMediaMessages
        .map((message) => message.messageId)
        .toSet();
    if (!force && setEquals(_data.galleryMessageIds, messageIds)) return;

    final messagesByMediaId = <String, List<StoredMessage>>{};
    for (final message in storedMediaMessages) {
      final mediaFile = _data.mediaFilesById[message.mediaId];
      if (mediaFile == null) continue;
      if (!MediaFileService(mediaFile).imagePreviewAvailable) continue;
      messagesByMediaId
          .putIfAbsent(mediaFile.mediaId, () => <StoredMessage>[])
          .add(message);
    }
    if (!mounted) return;

    final previousItems = {
      for (final item in _data.galleryItems)
        item.mediaService.mediaFile.mediaId: item,
    };
    final nextItems = <MemoryItem>[];
    for (final entry in messagesByMediaId.entries) {
      final mediaFile = _data.mediaFilesById[entry.key]!;
      final previous = previousItems[entry.key];
      if (previous != null &&
          previous.mediaService.mediaFile == mediaFile &&
          listEquals(previous.messages, entry.value)) {
        nextItems.add(previous);
      } else {
        nextItems.add(
          MemoryItem(
            mediaService: MediaFileService(mediaFile),
            messages: entry.value,
          ),
        );
      }
    }

    final previousOrder = _data.galleryItems
        .map((item) => item.mediaService.mediaFile.mediaId)
        .toList();
    final nextOrder = nextItems
        .map((item) => item.mediaService.mediaFile.mediaId)
        .toList();
    if (listEquals(previousOrder, nextOrder)) {
      // Preserve the list identity when its indexes are unchanged. Media rows
      // cache their gallery index, so replacing this list on every media status
      // update made every visible preview scan the whole gallery again.
      for (var i = 0; i < nextItems.length; i++) {
        _data.galleryItems[i] = nextItems[i];
      }
    } else {
      _data.galleryItems = nextItems;
    }
    _data.galleryMessageIds = messageIds;
  }

  Future<void> scrollToMessage(String messageId) async {
    // A quoted story is not in the chat to scroll to. The user's own story
    // leads to their profile, which lists it with its viewers; a contact's
    // story leads nowhere.
    if (!_data.messagesById.containsKey(messageId)) {
      final quoted = await rust_messages.getMessage(
        id: messageId,
        transaction: currentDatabaseSession(),
      );
      if (quoted != null && quoted.isStory && !quoted.mediaStored) {
        if (quoted.senderId == null && mounted) {
          await context.push(Routes.settingsProfile);
        }
        return;
      }
    }
    var index = _data.chatItems.indexWhere(
      (x) => x.isMessage && x.message!.messageId == messageId,
    );
    while (index == -1 && _hasMoreMessages) {
      await _loadOlderMessages();
      index = _data.chatItems.indexWhere(
        (item) => item.isMessage && item.message!.messageId == messageId,
      );
    }
    if (index == -1 || !mounted || !itemScrollController.isAttached) return;
    focusedScrollItem = index;
    _notifyMessageDataChanged();
    await scrollToItemIfAttached(
      itemScrollController,
      // The list's first item is the typing indicator, the chat's items
      // follow from 1.
      index: index + 1,
      duration: const Duration(milliseconds: 300),
      alignment: 0.5,
    );
    Future.delayed(const Duration(milliseconds: 300), () {
      if (!context.mounted) return;
      focusedScrollItem = null;
      _notifyMessageDataChanged();
    });
  }

  @override
  Widget build(BuildContext context) => ChatNotificationListener(
    conversationId: widget.groupId,
    child: _buildChat(context),
  );

  Widget _buildChat(BuildContext context) {
    if (_group == null) {
      // Drawing nothing leaves the pushed route black until the group row
      // arrives, which is plainly visible whenever the database is busy. The
      // empty app bar keeps the back button reachable during that wait.
      return Scaffold(
        appBar: AppBar(),
        body: _conversationUnavailable
            ? Center(child: Text(context.lang.chatUnavailable))
            : _chatLoadFailed
            ? _chatLoadError()
            : null,
      );
    }
    final group = _group!;
    return Listener(
      onPointerDown: _onPointer,
      onPointerMove: _onPointer,
      child: GroupChatDesign(
        group: group,
        builder: (context, design) => ChatDesignTheme(
          design: design,
          child: _buildScaffold(context, group, design),
        ),
      ),
    );
  }

  void _onPointer(PointerEvent _) => _lastPointerAt = clock.now();

  Widget _buildChatBody(BuildContext context, Group group) {
    final showsComposer = !group.leftGroup && !_receiverDeletedAccount;
    final messages = ValueListenableBuilder<double>(
      valueListenable: _composerInset,
      builder: (context, inset, _) {
        final bottomInset = showsComposer ? inset : 0.0;
        return LayoutBuilder(
          builder: (context, constraints) {
            _listViewportHeight = constraints.maxHeight;
            _headerExtent = ChatHeader.extentOf(context);
            return ValueListenableBuilder<int>(
              valueListenable: _messageDataVersion,
              builder: (context, _, _) =>
                  _chatLoadFailed && _data.allMessages.isEmpty
                  ? _chatLoadError()
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ChatMessageActionScope(
                        ackedMessageIds: _data.ackedMessageIds,
                        failedMessageIds: _data.failedMessageIds,
                        deferredMessageIds: _data.deferredMessageIds,
                        receiverUnavailable:
                            _directContact(group)?.banned ?? false,
                        child: NotificationListener<ScrollMetricsNotification>(
                          onNotification: (n) {
                            _trackListScrollable(n.depth, n.metrics, n.context);
                            return false;
                          },
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (n) {
                              _trackListScrollable(
                                n.depth,
                                n.metrics,
                                n.context,
                              );
                              _identityRepaint.value++;
                              return false;
                            },
                            child: ScrollablePositionedList.builder(
                              // Lets the newest message rest above the
                              // floating composer, and older ones scroll
                              // on beneath it.
                              padding: EdgeInsets.only(
                                top: _headerExtent,
                                bottom: bottomInset,
                              ),
                              reverse: true,
                              itemCount:
                                  _data.chatItems.length +
                                  1 +
                                  (_loadingMessages ? 0 : 1),
                              itemScrollController: itemScrollController,
                              itemPositionsListener: itemPositionsListener,
                              findChildIndexCallback: (key) =>
                                  _listIndexOf(key, group),
                              itemBuilder: (context, i) {
                                if (i == 0) {
                                  return userService
                                          .currentUser
                                          .typingIndicators
                                      ? TypingIndicator(
                                          group: group,
                                          onGrown: _followNewest,
                                        )
                                      : Container();
                                }
                                i -= 1;
                                if (i == _data.chatItems.length) {
                                  return Padding(
                                    key: _overviewKey(group),
                                    padding: const EdgeInsets.only(top: 10),
                                    child: InChatGroupOverview(
                                      group: group,
                                      collapse: _headerCollapse,
                                      identityAnchors: _identityAnchors,
                                    ),
                                  );
                                }
                                if (_data.chatItems[i].isDate) {
                                  return ChatDateChip(
                                    key: _chatItemKey(_data.chatItems[i]),
                                    item: _data.chatItems[i],
                                  );
                                } else if (_data.chatItems[i].isGroupAction) {
                                  return ChatGroupAction(
                                    key: _chatItemKey(_data.chatItems[i]),
                                    action: _data.chatItems[i].groupAction!,
                                    contactsById: _data.contactsById,
                                  );
                                } else {
                                  final chatMessage =
                                      _data.chatItems[i].message!;
                                  return BlinkWidget(
                                    key: _chatItemKey(_data.chatItems[i]),
                                    enabled: focusedScrollItem == i,
                                    child: AnimatedNewMessage(
                                      key: Key('anim_${chatMessage.messageId}'),
                                      messageId: chatMessage.messageId,
                                      animateIds:
                                          _animationState.animateMessageIds,
                                      isOwnMessage:
                                          chatMessage.senderId == null,
                                      child: ChatListEntry(
                                        key: Key(chatMessage.messageId),
                                        message: _data.chatItems[i].message!,
                                        nextMessage: (i > 0)
                                            ? _data.chatItems[i - 1].message
                                            : null,
                                        prevMessage:
                                            ((i + 1) < _data.chatItems.length)
                                            ? _data.chatItems[i + 1].message
                                            : null,
                                        group: group,
                                        galleryItems: _data.galleryItems,
                                        userIdToContact: _data.contactsById,
                                        mediaFile: chatMessage.mediaId == null
                                            ? null
                                            : _data.mediaFilesById[chatMessage
                                                  .mediaId],
                                        reactions:
                                            _data
                                                .reactionsByMessageId[chatMessage
                                                .messageId] ??
                                            const [],
                                        messagesById: _data.messagesById,
                                        mediaFilesById: _data.mediaFilesById,
                                        useSharedData: true,
                                        scrollToMessage: scrollToMessage,
                                        onResponseTriggered: () {
                                          setState(() {
                                            quotesMessage = chatMessage;
                                          });
                                          textFieldFocus?.requestFocus();
                                        },
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
            );
          },
        );
      },
    );
    final searchBar = _searching
        ? ChatSearchBar(
            key: const ValueKey('search'),
            groupId: group.groupId,
            onShowMessage: scrollToMessage,
            onClose: _closeSearch,
          )
        : null;
    if (!showsComposer) {
      return Column(
        children: [
          Expanded(child: messages),
          ?searchBar,
          if (_receiverDeletedAccount)
            OnChatBackground(child: Text(context.lang.userDeletedAccount)),
        ],
      );
    }
    return MessageInput(
      group: group,
      quotesMessage: quotesMessage,
      textFieldFocus: textFieldFocus!,
      composing: _composing,
      panel: _inputPanel,
      onMessageSend: _sendMessage,
      onPanelChanged: (panel) {
        if (_inputPanel == panel) return;
        setState(() => _inputPanel = panel);
      },
      body: messages,
      floatingInset: _composerInset,
      onQuoteDismissed: () => setState(() => quotesMessage = null),
      replacement: searchBar,
    );
  }

  void _startSearch() {
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _inputPanel = ChatInputPanel.none;
    });
  }

  void _closeSearch() {
    FocusScope.of(context).unfocus();
    setState(() => _searching = false);
  }

  Widget _buildScaffold(BuildContext context, Group group, ChatDesign design) {
    // Back closes the search before it leaves the chat.
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _closeSearch();
      },
      child: _buildScaffoldBody(context, group, design),
    );
  }

  Widget _buildScaffoldBody(
    BuildContext context,
    Group group,
    ChatDesign design,
  ) {
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        if (_inputPanel != ChatInputPanel.none) {
          setState(() => _inputPanel = ChatInputPanel.none);
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: _inputPanel == ChatInputPanel.none,
        body: Stack(
          children: [
            Positioned.fill(
              child: ChatBodySafeArea(
                showingPicker: _inputPanel != ChatInputPanel.none,
                floatingTop: true,
                background: ChatBackground(design: design),
                floatingBottom: !group.leftGroup && !_receiverDeletedAccount,
                child: _buildChatBody(context, group),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              // Contacts update through the message data, mute included.
              child: ValueListenableBuilder<int>(
                valueListenable: _messageDataVersion,
                builder: (context, _, _) => _buildHeader(group),
              ),
            ),
            // Above the header, which it moves into.
            Positioned.fill(
              child: ValueListenableBuilder<int>(
                valueListenable: _messageDataVersion,
                builder: (context, _, _) => _buildIdentity(group),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(Group group) {
    return ChatHeader(
      group: group,
      muted: _isMuted(group),
      directContactId: _directContact(group)?.userId,
      onOpenProfile: () => _openProfile(group),
      onSearch: _startSearch,
    );
  }

  Widget _buildIdentity(Group group) {
    return ChatIdentity(
      group: group,
      contacts: _groupContacts,
      muted: _isMuted(group),
      anchors: _identityAnchors,
      repaint: _identityRepaint,
      verifyShieldKey: verifyShieldKey,
      onOpenProfile: () => _openProfile(group),
    );
  }

  /// The other person in a direct chat, as last updated.
  Contact? _directContact(Group group) {
    if (!group.isDirectChat || _groupContacts.isEmpty) return null;
    final contact = _groupContacts.first;
    return _data.contactsById[contact.userId] ?? contact;
  }

  /// A direct chat is muted through its contact.
  bool _isMuted(Group group) =>
      _directContact(group)?.notificationsMuted ?? group.notificationsMuted;

  Future<void> _openProfile(Group group) async {
    if (group.isDirectChat) {
      final member = await rust_groups.listGroupMembers(
        input: db_groups.GroupMembersQuery(
          groupId: group.groupId,
          activeOnly: false,
        ),
        transaction: currentDatabaseSession(),
      );
      if (!mounted || member.isEmpty) return;
      await context.push(Routes.profileContact(member.first.contactId));
    } else {
      await context.push(Routes.profileGroup(group.groupId));
    }
  }
}

Color getMessageColor(BuildContext context, bool isOther) {
  return isOther
      ? context.appColor(AppColor.chatBubbleReceived)
      : context.appColor(AppColor.chatBubbleSent);
}

class ChatItem {
  const ChatItem._({
    this.message,
    this.date,
    this.groupAction,
  });
  factory ChatItem.date(DateTime date) {
    return ChatItem._(date: date);
  }
  factory ChatItem.message(StoredMessage message) {
    return ChatItem._(message: message);
  }
  factory ChatItem.groupAction(GroupHistory groupAction) {
    return ChatItem._(groupAction: groupAction);
  }
  final GroupHistory? groupAction;
  final StoredMessage? message;
  final DateTime? date;
  bool get isMessage => message != null;
  bool get isDate => date != null;
  bool get isGroupAction => groupAction != null;
}

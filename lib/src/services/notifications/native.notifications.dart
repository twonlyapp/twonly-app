import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/log.dart';

/// Taps on notifications rendered natively (Android `MessagingStyle`) arrive
/// through a platform channel instead of the Firebase Messaging plugin, which
/// no longer owns background delivery.
///
/// Only opaque notification metadata crosses the channel; Flutter owns the
/// routing decision.
class NativeNotificationService {
  static const MethodChannel _channel = MethodChannel(
    'eu.twonly/notificationTap',
  );

  static const String _conversationIdKey = 'conversation_id';
  static const String _notificationKindKey = 'notification_kind';
  static const String _notificationIdsKey = 'notification_ids';
  static const String _badgeCountKey = 'badge_count';

  static final StreamController<NativeNotificationTap> _taps =
      StreamController<NativeNotificationTap>.broadcast();
  static final StreamController<void> _arrivals =
      StreamController<void>.broadcast();
  static String? _visibleConversation;

  /// The tables behind the chat list's unread state, which the badge mirrors:
  /// unopened messages, their media, the listed chats and game activity shown
  /// in place of a game card.
  static const Set<String> _badgeTables = {
    'messages',
    'media_files',
    'groups',
    'webxdc_updates',
  };

  /// Lives for the whole process: the badge has to follow the chat list for
  /// as long as the app runs.
  // ignore: cancel_subscriptions
  static StreamSubscription<List<String>>? _badgeChanges;
  static bool _badgeRefreshRunning = false;
  static bool _badgeRefreshQueued = false;

  /// Emits metadata for every native notification tapped while the app runs.
  static Stream<NativeNotificationTap> get taps => _taps.stream;

  /// Native delivery can happen in a separate process without a Rust commit
  /// broadcast reaching Flutter. Reconcile the outbox after presentation too.
  static Stream<void> get arrivals => _arrivals.stream;

  /// Messages and activity in a chat open their conversation. Incoming media,
  /// stories and contact requests stay on the chat overview. A reaction to
  /// the user's story opens the story, see [opensOwnStory].
  static bool opensConversation(String? kind) =>
      kind == 'text' ||
      kind == 'mention' ||
      kind == 'response' ||
      kind == 'sticker' ||
      kind == 'live_location' ||
      kind == 'flames_restored' ||
      kind == 'vacation' ||
      kind == 'vacation_end' ||
      kind == 'webxdc' ||
      kind == 'story_reply' ||
      kind == 'reaction' ||
      kind == 'stored_media' ||
      kind == 'reopened_media' ||
      kind == 'stored_story' ||
      kind == 'added_to_group';

  /// A reaction to the user's story is shown on the story, not in a chat.
  static bool opensOwnStory(String? kind) => kind == 'story_reaction';

  static void init() {
    _startBadgeSync();
    if (!Platform.isAndroid && !Platform.isIOS) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationArrived') {
        _arrivals.add(null);
        unawaited(refreshBadgeCount());
        return;
      }
      if (call.method != 'onNotificationTapped') return;
      _taps.add(_tapOf(call.arguments));
    });
  }

  /// Keeps native presentation from racing the open conversation's cleanup.
  static Future<void> setConversationVisible(
    String conversationId, {
    required bool visible,
  }) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (visible) {
      _visibleConversation = conversationId;
    } else if (_visibleConversation == conversationId) {
      _visibleConversation = null;
    } else {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setVisibleConversation', {
        _conversationIdKey: _visibleConversation,
      });
    } catch (e) {
      Log.error('Could not update the visible notification conversation: $e');
    }
  }

  /// Keeps the iOS app icon badge equal to the unread chats the chat list
  /// shows. The notification service extension sets it on each push; this
  /// covers everything the user does in the app.
  static void _startBadgeSync() {
    if (!Platform.isIOS || _badgeChanges != null) return;
    try {
      _badgeChanges = watchRustDatabaseChanges().listen(
        (tables) {
          // An empty batch means Rust could not say what changed, so the
          // unread state has to be assumed stale as well.
          if (tables.isNotEmpty && !tables.any(_badgeTables.contains)) return;
          unawaited(refreshBadgeCount());
        },
        onError: (Object error) {
          Log.error('Notification badge change stream failed: $error');
        },
      );
    } catch (e) {
      Log.error('Could not watch the unread state for the badge: $e');
      return;
    }
    unawaited(refreshBadgeCount());
  }

  /// Reads the badge from Rust, the same number the notification service
  /// extension uses, and writes it to the app icon. Bursts of database
  /// changes collapse into one more read after the one in flight.
  static Future<void> refreshBadgeCount() async {
    if (!Platform.isIOS || AppState.isAppInBackground) return;
    if (_badgeRefreshRunning) {
      _badgeRefreshQueued = true;
      return;
    }
    _badgeRefreshRunning = true;
    try {
      do {
        _badgeRefreshQueued = false;
        final count = await RustApi.notificationBadgeCount();
        if (AppState.isAppInBackground) return;
        await _channel.invokeMethod<void>('setBadgeCount', {
          _badgeCountKey: count,
        });
      } while (_badgeRefreshQueued);
    } catch (e) {
      if (!AppState.isAppInBackground) {
        Log.error('Could not update the app icon badge: $e');
      }
    } finally {
      _badgeRefreshRunning = false;
    }
  }

  /// Acknowledges notifications of a conversation the user just opened and
  /// withdraws their alerts, preserving media that has not been opened yet.
  static Future<void> clearConversation(String conversationId) async {
    if (conversationId.isEmpty) return;
    try {
      final notificationIds = await RustApi.clearConversationNotifications(
        conversationId: conversationId,
      );
      await cancelNotifications(notificationIds);
    } catch (e) {
      Log.error('Could not clear the notifications of a conversation: $e');
    }
  }

  /// Acknowledges the contact requests the user just looked at. They belong to
  /// no conversation, so this is the only moment they can be cleared.
  static Future<void> clearContactRequests() async {
    try {
      final notificationIds = await RustApi.clearContactRequestNotifications();
      await cancelNotifications(notificationIds);
    } catch (e) {
      Log.error('Could not clear the contact request notifications: $e');
    }
  }

  /// Returns the tap that launched the app, or `null` when the app was not
  /// started from a native notification. The result is consumed once.
  static Future<NativeNotificationTap?> consumeInitialTap() async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'consumeInitialNotification',
      );
      if (result == null) return null;
      return _tapOf(result);
    } catch (e) {
      Log.error('Could not read the initial native notification: $e');
      return null;
    }
  }

  /// Opens the Android system page for the message channel, where the user
  /// picks its sound and vibration. Throws when the page cannot be opened.
  static Future<void> openChannelSettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openChannelSettings');
  }

  /// Withdraws notifications for messages that have just been opened. Native
  /// notification identifiers are strings on iOS and stable hashes on Android,
  /// so the conversion stays in the platform implementation.
  static Future<void> cancelNotifications(
    Iterable<String> notificationIds,
  ) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    final ids = notificationIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('cancelNotifications', {
        _notificationIdsKey: ids,
      });
    } catch (e) {
      Log.error('Could not withdraw opened-message notifications: $e');
    }
  }

  static String? _conversationIdOf(Object? arguments) {
    if (arguments is! Map) return null;
    final conversationId = arguments[_conversationIdKey];
    if (conversationId is! String || conversationId.isEmpty) return null;
    return conversationId;
  }

  static String? _notificationKindOf(Object? arguments) {
    if (arguments is! Map) return null;
    final notificationKind = arguments[_notificationKindKey];
    if (notificationKind is! String || notificationKind.isEmpty) return null;
    return notificationKind;
  }

  static NativeNotificationTap _tapOf(Object? arguments) => (
    conversationId: _conversationIdOf(arguments),
    kind: _notificationKindOf(arguments),
  );
}

typedef NativeNotificationTap = ({String? conversationId, String? kind});

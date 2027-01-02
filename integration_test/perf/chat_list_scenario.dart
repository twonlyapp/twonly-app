// Seeds the account from docs/perf: two pinned chats, about two dozen active
// ones and 41 archived, with photo and drawn avatars, labels, verified badges,
// streaks that are about to run out, reactions and every message state the
// list can show. Wipes all app data first.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/bridge/groups.dart';
import 'package:twonly/core/bridge/wrapper/app_database.dart';
import 'package:twonly/core/database/app.dart' as raw;
import 'package:twonly/core/user_config.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';
import 'package:twonly/src/visual/avatar/avatar_svg.dart';
import 'package:twonly/src/visual/release_notes/release_notes_0_6_0.dart';

const _myUserId = 8100;

/// How a chat's newest message stands, as the subtitle shows it.
enum _Last {
  /// A snap that was not opened yet: red square, chat icon on the right.
  receivedUnopened,

  /// A snap that was opened, with a reaction emoji when one is given.
  received,

  /// Sent and not opened yet: filled arrow.
  sent,

  /// Sent and opened: outlined arrow, or the reaction emoji.
  opened,

  /// A snap the other side saved.
  stored,

  /// Nothing recent: only the time and the streak.
  none,
}

class _Chat {
  const _Chat(
    this.name,
    this.last,
    this.ago, {
    this.flames = 0,
    this.expiring = false,
    this.reaction,
    this.members = 0,
    this.photo,
    this.label,
    this.verified = true,
    this.pinned = false,
    this.archived = false,
  });

  final String name;
  final _Last last;
  final Duration ago;
  final int flames;
  final bool expiring;
  final String? reaction;

  /// More than zero makes it a group with this many members.
  final int members;
  final String? photo;
  final String? label;
  final bool verified;
  final bool pinned;
  final bool archived;

  bool get isGroup => members > 0;
}

/// The chat list from the three screenshots, top to bottom.
const List<_Chat> _chats = [
  _Chat(
    'Liunie',
    _Last.received,
    Duration(hours: 12),
    flames: 413,
    reaction: '🚨',
    photo: 'avatar_nora.webp',
    pinned: true,
  ),
  _Chat(
    'Lol',
    _Last.received,
    Duration(days: 1),
    flames: 13,
    expiring: true,
    reaction: '😳',
    members: 4,
    pinned: true,
  ),
  _Chat(
    'Sophie',
    _Last.receivedUnopened,
    Duration(minutes: 34),
    photo: 'sticker_cap.webp',
  ),
  _Chat(
    'Anna-Lena',
    _Last.received,
    Duration(hours: 2),
    flames: 5,
    photo: 'avatar_amara.webp',
  ),
  _Chat(
    'Latternchen Fokussiert',
    _Last.stored,
    Duration(days: 1),
    flames: 1,
    expiring: true,
    reaction: '😳',
    members: 5,
  ),
  _Chat(
    'tim',
    _Last.received,
    Duration(hours: 13),
    flames: 3,
    expiring: true,
    reaction: '😳',
  ),
  _Chat(
    'Philipp',
    _Last.sent,
    Duration(hours: 14),
    flames: 2,
    photo: 'sticker_scooter.webp',
  ),
  _Chat('Luise', _Last.opened, Duration(hours: 16), flames: 49, reaction: '❤'),
  _Chat('Lotte', _Last.opened, Duration(hours: 16)),
  _Chat(
    'Tim',
    _Last.opened,
    Duration(hours: 17),
    flames: 18,
    reaction: '💪',
    photo: 'avatar_me.webp',
    label: 'Raphael',
  ),
  _Chat(
    'Raphael',
    _Last.opened,
    Duration(hours: 17),
    flames: 5,
    expiring: true,
    reaction: '💪',
    photo: 'patagonia_avatar.webp',
  ),
  _Chat(
    'Elli',
    _Last.opened,
    Duration(hours: 17),
    flames: 6,
    expiring: true,
    photo: 'sticker_tent_lake.webp',
  ),
  _Chat('Jonas', _Last.opened, Duration(hours: 16), label: 'TUDa'),
  _Chat('Tobi', _Last.opened, Duration(hours: 18), reaction: '🤙'),
  _Chat('Patrick', _Last.sent, Duration(hours: 18), photo: 'avatar_nora.webp'),
  _Chat('testiiin', _Last.none, Duration(days: 1), flames: 122, expiring: true),
  _Chat(
    'Moritz',
    _Last.sent,
    Duration(days: 1),
    photo: 'avatar_me.webp',
    label: 'TUDa',
  ),
  _Chat(
    'Müllis-Fans',
    _Last.opened,
    Duration(days: 1),
    flames: 8,
    expiring: true,
    members: 6,
  ),
  _Chat(
    'simson',
    _Last.none,
    Duration(days: 1),
    label: 'Raphael',
    verified: false,
  ),
  _Chat(
    'hensch.a',
    _Last.none,
    Duration(days: 1),
    flames: 5,
    expiring: true,
    photo: 'sticker_cap.webp',
  ),
  _Chat(
    'Ellafans 🐕',
    _Last.none,
    Duration(days: 1),
    flames: 1,
    expiring: true,
    members: 3,
    verified: false,
  ),
  _Chat('leonik', _Last.none, Duration(days: 1)),
  _Chat('HSO Hackers', _Last.none, Duration(days: 1), members: 4),
  _Chat('Steffen', _Last.none, Duration(days: 1), label: 'MBTI'),
  _Chat('Jonas', _Last.none, Duration(days: 2), label: 'MBTI'),
  _Chat('Katharina', _Last.stored, Duration(days: 4), reaction: '😂'),
];

const _archivedCount = 41;

/// Label name, text color, background color.
const _labels = [
  ('Raphael', 0xFFFFFFFF, 0xFF4DB6AC),
  ('TUDa', 0xFFFFFFFF, 0xFFF48A8A),
  ('MBTI', 0xFFFFFFFF, 0xFF3D3D3D),
];

class ChatListScenario {
  ChatListScenario({required this.assetDir, this.language = 'de'});

  /// Where the photo avatars were pushed to (scripts/chat_list_perf.sh).
  final String assetDir;
  final String language;
  final DateTime now = DateTime.now();
  final Random _random = Random(7);
  int _nextUserId = _myUserId + 1;

  int _ago(Duration duration) => _seconds(now.subtract(duration));

  String _id() {
    String hex(int length) => List.generate(
      length,
      (_) => _random.nextInt(16).toRadixString(16),
    ).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
  }

  Future<void> seed() async {
    await _wipe();
    await _saveUser();
    final labelIds = await _insertLabels();
    final ownPhoto = _photo('avatar_me.webp');
    if (ownPhoto != null) {
      final (width, height) = await _imageSize(ownPhoto);
      await _execute(
        'UPDATE own_custom_avatar SET webp = ?, sha256 = ?, width = ?, '
        'height = ?, accepted_contacts_only = 1, source_revision = 1',
        [ownPhoto, _sha(ownPhoto), width, height],
      );
    }

    final chats = [
      ..._chats,
      for (var i = 0; i < _archivedCount; i++)
        _Chat(
          'Archiv ${i + 1}',
          i.isEven ? _Last.opened : _Last.none,
          Duration(days: 5 + i % 20),
          members: i % 7 == 3 ? 3 : 0,
          archived: true,
        ),
    ];
    for (final chat in chats) {
      await _seedChat(chat, labelIds);
    }
    // Rust rasterises every avatar once; the real app has them cached.
    final contacts = await _select('SELECT user_id FROM contacts');
    await RustApi.currentUserAvatarPath();
    for (final row in contacts) {
      await RustApi.ensureAvatarPng(contactId: row['user_id']! as int);
    }
  }

  Future<void> _wipe() async {
    final tables = await _select(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' "
      "AND name NOT IN ('_sqlx_migrations', 'app_metadata')",
    );
    await withDatabaseTransaction(() async {
      final session = currentDatabaseSession();
      await _execute('PRAGMA defer_foreign_keys = ON', const [], session);
      for (final row in tables) {
        final name = (row['name']! as String).replaceAll('"', '""');
        await _execute('DELETE FROM "$name"', const [], session);
      }
      await _execute(
        'DELETE FROM pending_media_file_removals',
        const [],
        session,
      );
      await _execute(
        'INSERT INTO own_custom_avatar(singleton) VALUES (1)',
        const [],
        session,
      );
    });
    for (final folder in ['mediafiles', 'avatars', 'notification_avatars']) {
      final directory = Directory('${AppEnvironment.supportDir}/$folder');
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    }
  }

  Future<void> _saveUser() async {
    final user =
        UserConfig(
            hqImages: false,
            userId: _myUserId,
            username: 'perf',
            displayName: 'Perf',
            appVersion: AppState.latestAppVersionId,
            avatarCounter: 1,
            isDeveloper: false,
            deviceId: 0,
            setupProfile: SetupProfile.standard,
            subscriptionPlan: 'Tester',
            themeMode: ThemeMode.light,
            requestedAudioPermission: true,
            hideMemoriesBackupReminder: true,
            enableDatabaseLogging: false,
            automaticallyMarkEqualMediaFilesAsOpened: false,
            showNewsShortcut: false,
            locationFilter: true,
            showStoreReviewPrompt: false,
            showShowImagePreviewWhenSending: false,
            startWithCameraOpen: true,
            storeMediaFilesInGallery: false,
            storeLocationInMemories: false,
            autoStoreAllSendUnlimitedMediaFiles: false,
            typingIndicators: true,
            storyNotifications: true,
            notificationsDisabled: false,
            reactionNotificationsDisabled: false,
            alwaysShowStories: false,
            showRestoreFlame: false,
            animateStreakIcon: true,
            allowErrorTrackingViaSentry: false,
            screenLockEnabled: false,
            isCloudBackupEnabled: false,
            twonlyScoreVisibility: TwonlyScoreVisibility.everyone,
            isUserDiscoveryEnabled: false,
            requiredSendImages: 4,
            userDiscoveryThreshold: 3,
            userDiscoveryRequiresManualApproval: false,
            userDiscoverySharePromotion: false,
            userDiscoveryInitializationError: false,
            askForFriendPromotions: false,
            currentPreKeyIndexStart: 100000,
            currentSignedPreKeyIndexStart: 100000,
            hideChangeLog: true,
            hideMemoriesBackupPromo: true,
            hideWidgetShareExplainer: true,
            hiddenFromUsernameSearch: false,
            hideUnwantedRequestsHint: true,
            updateFcmToken: false,
            canUseLoginTokenForAuth: false,
            isBackupEnabled: false,
            skipSetupPages: true,
            hasZoomed: true,
          )
          ..avatarSvg = _randomAvatar()
          ..language = language
          ..lastReleaseNotesVersion = releaseNotes060Version;
    await UserService.save(user);
    userService.isUserCreated = true;
  }

  Future<Map<String, int>> _insertLabels() async {
    final ids = <String, int>{};
    for (final (index, (name, text, background)) in _labels.indexed) {
      final id = index + 1;
      await _execute(
        'INSERT INTO contact_groups(id, name, text_color, background_color, '
        'show_as_shortcut, show_as_label) VALUES (?, ?, ?, ?, 0, 1)',
        [id, name, text, background],
      );
      ids[name] = id;
    }
    return ids;
  }

  String _randomAvatar() {
    T pick<T>(List<T> values) => values[_random.nextInt(values.length)];
    return avatarSvg({
      AvatarPart.hair: pick(HairStyles.values),
      AvatarPart.hairColor: pick(HairColors.values),
      AvatarPart.skin: pick(SkinColors.values),
      AvatarPart.outfit: pick(OutfitTypes.values),
      AvatarPart.outfitColor: pick(OutfitColors.values),
      AvatarPart.accessories: _random.nextInt(4) == 0
          ? Accessories.Sunglasses
          : Accessories.Nothing,
      AvatarPart.mouth: pick([Mouths.Smile, Mouths.Default, Mouths.Twinkle]),
    });
  }

  Future<int> _insertContact(
    String name, {
    required bool verified,
    String? photo,
  }) async {
    final id = _nextUserId++;
    await _execute(
      'INSERT INTO contacts(user_id, username, display_name, '
      'avatar_svg_compressed, sender_profile_counter, accepted, verified, '
      'created_at, media_send_counter, media_received_counter) '
      'VALUES (?, ?, ?, ?, 1, 1, ?, ?, ?, ?)',
      [
        id,
        '${name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '')}$id',
        name,
        Uint8List.fromList(utf8.encode(_randomAvatar())),
        verified,
        _ago(const Duration(days: 300)),
        40 + _random.nextInt(200),
        40 + _random.nextInt(200),
      ],
    );
    if (verified) {
      await _execute(
        'INSERT INTO key_verifications(contact_id, type, created_at) '
        "VALUES (?, 'qrScanned', ?)",
        [id, _ago(const Duration(days: 200))],
      );
    }
    final bytes = photo == null ? null : _photo(photo);
    if (bytes != null) {
      final (width, height) = await _imageSize(bytes);
      await _execute(
        'INSERT INTO received_custom_avatars(contact_id, applied_counter, '
        'webp, sha256, width, height) VALUES (?, 1, ?, ?, ?, ?)',
        [id, bytes, _sha(bytes), width, height],
      );
    }
    return id;
  }

  Future<void> _seedChat(_Chat chat, Map<String, int> labelIds) async {
    final members = <int>[];
    for (var i = 0; i < max(1, chat.members); i++) {
      members.add(
        await _insertContact(
          chat.isGroup ? '${chat.name} ${i + 1}' : chat.name,
          verified: chat.verified,
          photo: chat.isGroup && i.isEven ? _groupPhoto(i) : chat.photo,
        ),
      );
    }
    final groupId = chat.isGroup
        ? _id()
        : directChatId(userId: _myUserId, otherUserId: members.single);

    // A streak only shows while both sides exchanged media recently; an
    // expiring one was last answered the day before yesterday.
    final startOfToday = DateTime(now.year, now.month, now.day);
    final hasFlames = chat.flames > 0;
    final lastReceived = chat.expiring
        ? _seconds(startOfToday.subtract(const Duration(hours: 30)))
        : _ago(chat.ago + const Duration(minutes: 20));
    await _execute(
      'INSERT INTO groups(group_id, group_name, is_direct_chat, '
      'is_group_admin, joined_group, pinned, archived, flame_counter, '
      'max_flame_counter, last_message_send, last_message_received, '
      'last_flame_counter_change, delete_messages_after_milliseconds, '
      'total_media_counter, created_at, last_message_exchange) '
      'VALUES (?, ?, ?, 1, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        groupId,
        chat.name,
        !chat.isGroup,
        chat.pinned,
        chat.archived,
        chat.flames,
        chat.flames,
        if (hasFlames) _ago(chat.ago) else null,
        if (hasFlames) lastReceived else null,
        if (hasFlames) _ago(const Duration(hours: 4)) else null,
        // Nothing seeded is purged while the benchmark runs.
        const Duration(days: 60).inMilliseconds,
        chat.flames * 3 + 10,
        _ago(const Duration(days: 300)),
        _ago(chat.ago),
      ],
    );
    for (final member in members) {
      await _execute(
        'INSERT INTO group_members(group_id, contact_id, member_state, '
        "created_at) VALUES (?, ?, 'normal', ?)",
        [groupId, member, _ago(const Duration(days: 200))],
      );
    }
    final label = chat.label;
    if (label != null) {
      await _execute(
        'INSERT INTO contact_group_members(contact_group_id, user_id) '
        'VALUES (?, ?)',
        [labelIds[label], members.first],
      );
    }

    // Older history the summary queries have to look past.
    final historyStart = chat.ago + const Duration(days: 3);
    for (var i = 0; i < 25; i++) {
      final ago = historyStart + Duration(minutes: 13 * i);
      final sender = i.isEven ? null : members[i % members.length];
      if (i % 3 == 0) {
        await _media(groupId, sender, ago, opened: true);
      } else {
        await _message(
          groupId,
          sender: sender,
          type: 'text',
          content: 'Nachricht $i',
          ago: ago,
          opened: true,
        );
      }
    }

    final friend = members.first;
    final String? lastId;
    switch (chat.last) {
      case _Last.receivedUnopened:
        lastId = await _media(groupId, friend, chat.ago);
      case _Last.received:
        lastId = await _media(groupId, friend, chat.ago, opened: true);
      case _Last.sent:
        lastId = await _media(groupId, null, chat.ago);
      case _Last.opened:
        lastId = await _media(groupId, null, chat.ago, opened: true);
      case _Last.stored:
        lastId = await _media(
          groupId,
          friend,
          chat.ago,
          opened: true,
          stored: true,
        );
      case _Last.none:
        lastId = null;
    }
    final reaction = chat.reaction;
    if (reaction != null && lastId != null) {
      final fromMe = chat.last == _Last.received || chat.last == _Last.stored;
      await _execute(
        'INSERT INTO reactions(message_id, emoji, sender_id) VALUES (?, ?, ?)',
        [lastId, reaction, if (fromMe) null else friend],
      );
    }
  }

  String? _groupPhoto(int index) => const [
    'avatar_amara.webp',
    'avatar_nora.webp',
    'sticker_cap.webp',
  ][index ~/ 2 % 3];

  Future<String> _media(
    String groupId,
    int? sender,
    Duration ago, {
    bool opened = false,
    bool stored = false,
  }) async {
    final mediaId = _id();
    final fromMe = sender == null;
    await _execute(
      'INSERT INTO media_files(media_id, type, upload_state, download_state, '
      'display_limit_in_milliseconds, created_at) '
      "VALUES (?, 'image', ?, ?, 10000, ?)",
      [
        mediaId,
        if (fromMe) 'uploaded' else null,
        if (fromMe) null else 'ready',
        _ago(ago),
      ],
    );
    return _message(
      groupId,
      sender: sender,
      type: 'media',
      mediaId: mediaId,
      ago: ago,
      opened: opened,
      mediaStored: stored,
    );
  }

  Future<String> _message(
    String groupId, {
    required int? sender,
    required String type,
    required Duration ago,
    String? content,
    String? mediaId,
    bool mediaStored = false,
    bool opened = false,
  }) async {
    final id = _id();
    final created = _ago(ago);
    await _execute(
      'INSERT INTO messages(group_id, message_id, sender_id, type, content, '
      'media_id, media_stored, opened_at, opened_by_all, created_at, '
      'ack_by_server, ack_by_user) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        groupId,
        id,
        sender,
        type,
        content,
        mediaId,
        mediaStored,
        if (opened) created + 30 else null,
        if (opened && sender == null) created + 30 else null,
        created,
        created + 1,
        created + 2,
      ],
    );
    return id;
  }

  Uint8List? _photo(String name) {
    final file = File('$assetDir/$name');
    return file.existsSync() ? file.readAsBytesSync() : null;
  }

  Future<(int, int)> _imageSize(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final size = (frame.image.width, frame.image.height);
    frame.image.dispose();
    codec.dispose();
    return size;
  }
}

Uint8List _sha(Uint8List bytes) =>
    Uint8List.fromList(sha256.convert(bytes).bytes);

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

Future<void> _execute(
  String statement, [
  List<Object?> arguments = const [],
  DatabaseSession? session,
]) async {
  final values = arguments.map(_value).toList();
  if (session == null) {
    await RustAppDatabase.execute(statement: statement, arguments: values);
  } else {
    await RustAppDatabase.executeInSession(
      statement: statement,
      arguments: values,
      session: session,
    );
  }
}

Future<List<Map<String, Object?>>> _select(
  String statement, [
  List<Object?> arguments = const [],
]) async {
  final result = await RustAppDatabase.select(
    statement: statement,
    arguments: arguments.map(_value).toList(),
  );
  return [
    for (final row in result.rows)
      Map.fromIterables(
        result.columns,
        row.values.map((value) => value.textValue ?? value.integerValue),
      ),
  ];
}

raw.SqlValue _value(Object? value) => switch (value) {
  null => const raw.SqlValue(kind: 0),
  bool() => raw.SqlValue(kind: 1, integerValue: value ? 1 : 0),
  int() => raw.SqlValue(kind: 1, integerValue: value),
  double() => raw.SqlValue(kind: 2, realValue: value),
  String() => raw.SqlValue(kind: 3, textValue: value),
  Uint8List() => raw.SqlValue(kind: 4, blobValue: value),
  _ => throw ArgumentError.value(value),
};

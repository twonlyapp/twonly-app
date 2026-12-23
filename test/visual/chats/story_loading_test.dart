import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/chats/media_viewer.view.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_content_renderer.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_viewer_bottom_navigation.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_viewer_message_input.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/reaction_buttons.comp.dart';

import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

class _StoryLoadingApi extends NativeTestApi {
  final opened = <(int, String)>[];
  final downloads = <String>[];
  final pendingReceipts = <Completer<void>>[];
  Future<void> Function(String)? onDownload;
  int bulkDownloads = 0;
  String? delayedMediaId;
  Completer<void>? mediaWatchReady;
  bool waitingForMediaWatch = false;

  @override
  Stream<db_mediafiles.MediaCollection>
  crateBridgeDatabaseMediafilesWatchMediaFiles({
    required db_mediafiles.MediaQuery input,
    required DatabaseWatch control,
  }) async* {
    if (input.ids.contains(delayedMediaId)) {
      waitingForMediaWatch = true;
      await mediaWatchReady?.future;
    }
    yield* super.crateBridgeDatabaseMediafilesWatchMediaFiles(
      input: input,
      control: control,
    );
  }

  @override
  Future<void> crateBridgeApiRustApiNotifyMessagesOpened({
    required int contactId,
    required List<String> messageIds,
  }) async {
    opened.addAll([for (final id in messageIds) (contactId, id)]);
    final pending = Completer<void>();
    pendingReceipts.add(pending);
    await pending.future;
  }

  @override
  Future<void> crateBridgeApiRustApiDownloadMedia({
    required String mediaId,
  }) async {
    downloads.add(mediaId);
    await onDownload?.call(mediaId);
  }

  @override
  Future<void> crateBridgeApiRustApiDownloadPendingMedia() async {
    bulkDownloads++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _StoryLoadingApi();
  final cache = PaintingBinding.instance.imageCache;
  final media = <String, MediaFileService>{};
  late TestDatabase database;
  late Directory directory;

  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(
      UserService()
        ..currentUser = testUserConfig(
          userId: 1,
          username: 'me',
          displayName: 'Me',
          subscriptionPlan: 'Free',
          currentSetupPage: null,
          appVersion: 0,
        ),
    );
    api
      ..opened.clear()
      ..downloads.clear()
      ..pendingReceipts.clear()
      ..onDownload = null
      ..delayedMediaId = null
      ..mediaWatchReady = null
      ..waitingForMediaWatch = false
      ..bulkDownloads = 0;
    cache
      ..clear()
      ..clearLiveImages();
    media.clear();
    directory = await Directory.systemTemp.createTemp('story-loading-');
    AppEnvironment.initTesting(customSupportDir: directory.path);
    database = await TestDatabase.create();
    await database.customStatement(
      "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'Friend', 1)",
    );
    await database.customStatement(
      "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('chat', 'Friend', 1)",
    );
    await database.customStatement(
      "INSERT INTO group_members(group_id, contact_id) VALUES ('chat', 7)",
    );
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (var index = 0; index < 4; index++) {
      final id = 'image-$index';
      await database.customStatement(
        "INSERT INTO media_files(media_id, type, download_state) VALUES (?, 'image', 'ready')",
        [id],
      );
      await database.customStatement(
        "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, is_story, created_at) VALUES (?, 'chat', 7, 'media', ?, 1, ?)",
        ['message-$index', id, now - 60 + index],
      );
      final file = (await rust_mediafiles.getMediaFile(
        id: id,
        transaction: currentDatabaseSession(),
      ))!;
      media[id] = MediaFileService(file);
      await File(
        'assets/images/default_avatar.png',
      ).copy(media[id]!.tempPath.path);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('eu.twonly/screen_protection'),
          (_) async => null,
        );
  });

  tearDown(() async {
    for (final receipt in api.pendingReceipts) {
      if (!receipt.isCompleted) receipt.complete();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('eu.twonly/screen_protection'),
          null,
        );
    cache
      ..clear()
      ..clearLiveImages();
    await locator.reset();
    await directory.delete(recursive: true);
    AppEnvironment.initTesting();
  });

  bool cached(String id) => isViewerImageCached(media[id]!.tempPath);

  String? displayed(WidgetTester tester) {
    final renderer = find.byType(MediaContentRenderer);
    if (renderer.evaluate().isEmpty) return null;
    return tester
        .widget<MediaContentRenderer>(renderer)
        .currentMedia
        ?.mediaFile
        .mediaId;
  }

  Future<void> pumpViewer(
    WidgetTester tester, {
    bool own = false,
    bool waitForMedia = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaViewerView.story(
          own ? const StorySource.own() : const StorySource.contact(7),
        ),
      ),
    );
    if (!waitForMedia) return;
    await pumpNative(
      tester,
      until: () => find.byType(MediaContentRenderer).evaluate().isNotEmpty,
    );
  }

  testWidgets(
    'a closed database during download retries the same story on resume',
    (tester) async {
      await runNative(tester, () async {
        await media['image-0']!.tempPath.delete();
        await rust_mediafiles.updateMediaFiles(
          id: 'image-0',
          patch: const MediaFilePatch(
            downloadState: NullableText(value: 'pending'),
          ),
          transaction: currentDatabaseSession(),
        );
      });
      var attempts = 0;
      api.onDownload = (id) async {
        if (attempts++ == 0) {
          throw Exception('attempted to acquire a connection on a closed pool');
        }
        await File(
          'assets/images/default_avatar.png',
        ).copy(media[id]!.tempPath.path);
        await rust_mediafiles.updateMediaFiles(
          id: id,
          patch: const MediaFilePatch(
            downloadState: NullableText(value: 'ready'),
          ),
          transaction: currentDatabaseSession(),
        );
      };
      await pumpViewer(tester, waitForMedia: false);
      await pumpNative(tester, until: () => api.downloads.isNotEmpty);
      await tester.pump();
      expect(tester.takeException(), isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpNative(tester, until: () => displayed(tester) == 'image-0');
      expect(api.downloads.where((id) => id == 'image-0'), hasLength(2));
      expect(api.opened, [(7, 'message-0')]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('images display and advance while opened receipts are pending', (
    tester,
  ) async {
    await pumpViewer(tester);
    await pumpNative(
      tester,
      until: () => cached('image-1') && cached('image-2'),
    );
    expect(displayed(tester), 'image-0');
    expect(api.opened, [(7, 'message-0')]);
    expect(api.pendingReceipts.single.isCompleted, isFalse);
    expect(cached('image-3'), isFalse);
    // Preloading never marks an upcoming story as opened.
    expect(api.downloads, isEmpty);

    await tester.tap(find.byType(MediaContentRenderer));
    await pumpNative(tester, until: () => displayed(tester) == 'image-1');
    expect(api.opened, [(7, 'message-0'), (7, 'message-1')]);
    expect(
      api.pendingReceipts.every((receipt) => !receipt.isCompleted),
      isTrue,
    );
    await pumpNative(tester, until: () => cached('image-3'));
    api.pendingReceipts.first.completeError(StateError('receipt unavailable'));
    await tester.pump();
    expect(displayed(tester), 'image-1');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a week-long story stays playable after its first day', (
    tester,
  ) async {
    final now = DateTime.now();
    final posted = now.subtract(const Duration(days: 2));
    await runNative(
      tester,
      () => database.customStatement(
        "UPDATE messages SET created_at = ?, additional_message_data = ? WHERE message_id = 'message-0'",
        [
          posted.millisecondsSinceEpoch ~/ 1000,
          AdditionalMessageData(
            storyExpiresAtMs: Int64(
              posted.add(const Duration(days: 7)).millisecondsSinceEpoch,
            ),
          ).writeToBuffer(),
        ],
      ),
    );
    await pumpViewer(tester);
    expect(displayed(tester), 'image-0');
    expect(api.opened, [(7, 'message-0')]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'map stories keep reactions, replies and receipts tied to each author',
    (tester) async {
      final rows = await runNative(tester, () async {
        await database.customStatement(
          "UPDATE messages SET additional_message_data = ? WHERE message_id = 'message-0'",
          [
            AdditionalMessageData(
              photoLocation: PhotoLocationData(
                latitude: 52,
                longitude: 13,
                mapLeft: 0.2,
                mapTop: 0.6,
                mapWidth: 0.6,
                mapHeight: 0.2,
              ),
            ).writeToBuffer(),
          ],
        );
        await database.customStatement(
          "INSERT INTO contacts(user_id, username, accepted) VALUES (8, 'Other friend', 1)",
        );
        await database.customStatement(
          "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('other', 'Other friend', 1)",
        );
        await database.customStatement(
          "INSERT INTO group_members(group_id, contact_id) VALUES ('other', 8)",
        );
        await database.customStatement(
          "UPDATE messages SET sender_id = 8, group_id = 'other' WHERE message_id = 'message-1'",
        );
        return rust_messages.listMessages(
          input: db_messages.MessageQuery(
            filter: db_messages.MessageFilter.ids,
            ids: ['message-0', 'message-1'],
            nowMs: DateTime.now().millisecondsSinceEpoch,
          ),
          transaction: currentDatabaseSession(),
        );
      });
      rows.sort((a, b) => a.messageId.compareTo(b.messageId));
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaViewerView.story(
            StorySource.map(rows, initialMediaId: 'image-0'),
          ),
        ),
      );
      await pumpNative(tester, until: () => displayed(tester) == 'image-0');
      expect(
        tester
            .widget<MediaContentRenderer>(find.byType(MediaContentRenderer))
            .photoLocation,
        isNull,
      );
      expect(api.opened, [(7, 'message-0')]);
      await tester.tap(find.byType(MediaContentRenderer));
      await pumpNative(tester, until: () => displayed(tester) == 'image-1');
      expect(api.opened, [(7, 'message-0'), (8, 'message-1')]);
      final reactions = tester.widget<ReactionButtons>(
        find.byType(ReactionButtons),
      );
      expect(reactions.groupId, 'other');
      expect(reactions.messageId, 'message-1');
      tester
          .widget<MediaViewerBottomNavigationBar>(
            find.byType(MediaViewerBottomNavigationBar),
          )
          .onMessagePressed();
      await tester.pump();
      expect(
        tester
            .widget<MediaViewerMessageInput>(
              find.byType(MediaViewerMessageInput),
            )
            .group!
            .groupId,
        'other',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'cached stories advance without flashing a loader during metadata reads',
    (tester) async {
      await pumpViewer(tester);
      await pumpNative(tester, until: () => cached('image-1'));
      final ready = Completer<void>();
      api
        ..delayedMediaId = 'image-1'
        ..mediaWatchReady = ready;
      try {
        await tester.tap(find.byType(MediaContentRenderer));
        await pumpNative(tester, until: () => api.waitingForMediaWatch);
        expect(displayed(tester), 'image-0');
        expect(find.byType(ThreeRotatingDots), findsNothing);
        ready.complete();
        await pumpNative(
          tester,
          until: () {
            expect(find.byType(ThreeRotatingDots), findsNothing);
            return displayed(tester) == 'image-1';
          },
        );
        expect(api.opened, [(7, 'message-0'), (7, 'message-1')]);
        expect(tester.takeException(), isNull);
      } finally {
        if (!ready.isCompleted) ready.complete();
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'an uncached next story shows a loader until its download finishes',
    (tester) async {
      await runNative(tester, () async {
        await media['image-1']!.tempPath.delete();
        await rust_mediafiles.updateMediaFiles(
          id: 'image-1',
          patch: const MediaFilePatch(
            downloadState: NullableText(value: 'pending'),
          ),
          transaction: currentDatabaseSession(),
        );
      });
      final download = Completer<void>();
      api.onDownload = (id) async {
        await download.future;
        await File(
          'assets/images/default_avatar.png',
        ).copy(media[id]!.tempPath.path);
        await rust_mediafiles.updateMediaFiles(
          id: id,
          patch: const MediaFilePatch(
            downloadState: NullableText(value: 'ready'),
          ),
          transaction: currentDatabaseSession(),
        );
      };
      try {
        await pumpViewer(tester);
        await pumpNative(
          tester,
          until: () => api.downloads.contains('image-1'),
        );
        await tester.tap(find.byType(MediaContentRenderer));
        await pumpNative(
          tester,
          until: () => find.byType(ThreeRotatingDots).evaluate().isNotEmpty,
        );
        expect(displayed(tester), isNull);
        download.complete();
        await pumpNative(tester, until: () => displayed(tester) == 'image-1');
        expect(find.byType(ThreeRotatingDots), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!download.isCompleted) download.complete();
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets('upcoming images download and decode before they are opened', (
    tester,
  ) async {
    await runNative(tester, () async {
      await media['image-1']!.tempPath.delete();
      await rust_mediafiles.updateMediaFiles(
        id: 'image-1',
        patch: const MediaFilePatch(
          downloadState: NullableText(value: 'pending'),
        ),
        transaction: currentDatabaseSession(),
      );
    });
    final download = Completer<void>();
    api.onDownload = (id) async {
      await download.future;
      await File(
        'assets/images/default_avatar.png',
      ).copy(media[id]!.tempPath.path);
      await rust_mediafiles.updateMediaFiles(
        id: id,
        patch: const MediaFilePatch(
          downloadState: NullableText(value: 'ready'),
        ),
        transaction: currentDatabaseSession(),
      );
    };
    await pumpViewer(tester);
    await pumpNative(tester, until: () => api.downloads.isNotEmpty);
    expect(displayed(tester), 'image-0');
    expect(api.downloads, ['image-1']);
    expect(cached('image-1'), isFalse);
    expect(api.bulkDownloads, 0);
    download.complete();
    await pumpNative(tester, until: () => cached('image-1'));
    expect(api.opened, [(7, 'message-0')]);
    await tester.tap(find.byType(MediaContentRenderer));
    await pumpNative(tester, until: () => displayed(tester) == 'image-1');
    expect(api.downloads, ['image-1']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'closing a story during preloading safely finishes its download',
    (
      tester,
    ) async {
      await runNative(
        tester,
        () => rust_mediafiles.updateMediaFiles(
          id: 'image-1',
          patch: const MediaFilePatch(
            downloadState: NullableText(value: 'pending'),
          ),
          transaction: currentDatabaseSession(),
        ),
      );
      final download = Completer<void>();
      api.onDownload = (_) => download.future;
      await pumpViewer(tester);
      await pumpNative(tester, until: () => api.downloads.isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      download.complete();
      await pumpNative(tester);
      expect(cached('image-1'), isFalse);
      expect(api.opened, [(7, 'message-0')]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('own stories preload without sending opened receipts', (
    tester,
  ) async {
    await runNative(
      tester,
      () => database.customStatement('UPDATE messages SET sender_id = NULL'),
    );
    await pumpViewer(tester, own: true);
    await pumpNative(
      tester,
      until: () => cached('image-1') && cached('image-2'),
    );
    expect(displayed(tester), 'image-0');
    expect(api.opened, isEmpty);
    expect(api.downloads, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}

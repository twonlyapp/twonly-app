import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart';
import 'package:twonly/core/bridge/stories.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor.view.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_bottom_bar.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/sticker.layer.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

/// A player that cannot open the file, like a recording without any frame.
class _BrokenPlayer extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.error(
    PlatformException(
      code: 'VideoError',
      message: 'Video player had error: Source error',
    ),
  );

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {}

  @override
  Future<void> dispose(int playerId) async {}
}

class _EditorApi extends NativeTestApi {
  /// Fails the next sends the way a database closed in the background does.
  bool sendFails = false;
  int sends = 0;

  @override
  Future<void> crateBridgeApiRustApiSendMediaToGroups({
    required String mediaId,
    required List<String> groupIds,
    required bool widgetOnly,
    Uint8List? additionalMessageData,
    StoryAudience? storyAudience,
  }) async {
    sends++;
    if (sendFails) {
      throw AnyhowException(
        'attempted to acquire a connection on a closed pool',
      );
    }
  }

  late Completer<void> updateFinished;
  Completer<FilterLocation?>? locationRequest;
  int locationRequests = 0;

  @override
  Future<FilterLocation?> crateBridgeApiRustApiSharePhotoLocation() {
    locationRequests++;
    return locationRequest!.future;
  }

  @override
  Future<void> crateBridgeDatabaseMediafilesUpdateMediaFiles({
    required MediaFilePatch patch,
    required DatabaseSession transaction,
    String? id,
  }) async {
    try {
      await super.crateBridgeDatabaseMediafilesUpdateMediaFiles(
        id: id,
        patch: patch,
        transaction: transaction,
      );
    } finally {
      if (!updateFinished.isCompleted) updateFinished.complete();
    }
  }
}

final _group = Group(
  groupId: 'group-1',
  isGroupAdmin: true,
  isDirectChat: true,
  pinned: false,
  archived: false,
  joinedGroup: true,
  leftGroup: false,
  deletedContent: false,
  stateVersionId: 0,
  groupName: 'Test',
  totalMediaCounter: 1,
  alsoBestFriend: false,
  deleteMessagesAfterMilliseconds: 0,
  createdAtSeconds: databaseSeconds(DateTime(2026)),
  flameCounter: 0,
  maxFlameCounter: 0,
  lastMessageExchangeSeconds: databaseSeconds(DateTime(2026)),
  notificationsMuted: false,
);

void main() {
  final api = _EditorApi();
  var precisePermission = true;
  const locationChannel = MethodChannel('eu.twonly/location_metadata');
  late Directory files;
  setUpAll(() async {
    files = Directory.systemTemp.createTempSync('twonly-editor-');
    AppEnvironment.initTesting(
      customCacheDir: '${files.path}/cache',
      customSupportDir: '${files.path}/support',
    );
    await initializeNativeDatabase(api: api);
  });
  tearDownAll(() async {
    RustLib.dispose();
    files.deleteSync(recursive: true);
  });

  setUp(() async {
    api
      ..updateFinished = Completer<void>()
      ..locationRequest = null
      ..locationRequests = 0
      ..sendFails = false
      ..sends = 0;
    precisePermission = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          locationChannel,
          (_) async => precisePermission,
        );
    await locator.reset();
    locator.registerSingleton<UserService>(
      UserService()
        ..currentUser = testUserConfig(
          userId: 1,
          username: 'me',
          displayName: 'Me',
          subscriptionPlan: 'Free',
          currentSetupPage: null,
          appVersion: 193,
        ),
    );
    await TestDatabase.create();
    await testDatabase.customStatement(
      'INSERT INTO media_files(media_id, type, is_draft_media) VALUES '
      "('edited', 'gif', 1), ('another-draft', 'gif', 1), ('finished', 'image', 0)",
    );
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, null);
    await locator.reset();
  });

  for (final allowed in [true, false]) {
    testWidgets(
      'location pin shares hidden coordinates only with permission=$allowed',
      (tester) async {
        precisePermission = allowed;
        api.locationRequest = Completer<FilterLocation?>();
        await runNative(
          tester,
          () => testDatabase.customStatement(
            "INSERT INTO media_files(media_id, type, is_draft_media) VALUES ('location-edited', 'gif', 1)",
          ),
        );
        final edited = await runNative(
          tester,
          () => rust_mediafiles.getMediaFile(
            id: 'location-edited',
            transaction: currentDatabaseSession(),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ShareImageEditorView(
              sharedFromGallery: true,
              mediaFileService: MediaFileService(edited!),
              screenshotImage: ScreenshotImageHelper(
                file: File('assets/images/default_avatar.png'),
              ),
            ),
          ),
        );
        await pumpNative(
          tester,
          until: () =>
              find.byType(EditorBottomBar).evaluate().isNotEmpty &&
              !tester
                  .widget<EditorBottomBar>(find.byType(EditorBottomBar))
                  .isSending,
        );
        final dynamic state = tester.state(find.byType(ShareImageEditorView));
        AdditionalMessageData? metadata() =>
            // Inspect the public metadata method on the editor's private state.
            // ignore: avoid_dynamic_calls
            state.getAdditionalData() as AdditionalMessageData?;
        expect(metadata(), isNull);
        expect(userService.currentUser.locationFilter, isFalse);
        await tester.tap(find.byKey(const Key('includeMediaLocation')));
        if (allowed) {
          await pumpNative(tester, until: () => api.locationRequests == 1);
          expect(
            tester
                .widget<EditorBottomBar>(find.byType(EditorBottomBar))
                .isSending,
            isTrue,
          );
          api.locationRequest!.complete(
            const FilterLocation(
              latitude: 52,
              longitude: 13,
              accuracy: 5,
              fixTimestampMs: 1,
            ),
          );
        }
        await pumpNative(
          tester,
          until: () => !tester
              .widget<EditorBottomBar>(find.byType(EditorBottomBar))
              .isSending,
        );
        if (allowed) {
          expect(metadata()!.photoLocation.hideFilter, isTrue);
          expect(metadata()!.photoLocation.latitude, 52);
          expect(metadata()!.photoLocation.mapWidth, 0);
          await tester.tap(find.byKey(const Key('includeMediaLocation')));
          await tester.pump();
        } else {
          expect(api.locationRequests, 0);
        }
        expect(metadata(), isNull);
        expect(userService.currentUser.locationFilter, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpNative(tester, until: () => api.updateFinished.isCompleted);
      },
    );
  }

  Future<List<(String, int)>> drafts() async => [
    for (final row
        in await testDatabase
            .customSelect(
              'SELECT media_id, is_draft_media FROM media_files ORDER BY media_id',
            )
            .get())
      (row.read<String>('media_id'), row.read<int>('is_draft_media')),
  ];

  test('omitting the media ID is rejected without changing any rows', () async {
    final before = await drafts();
    await expectLater(
      rust_mediafiles.updateMediaFiles(
        patch: const MediaFilePatch(isDraftMedia: false),
        transaction: currentDatabaseSession(),
      ),
      throwsA(
        predicate<Object>(
          (error) => error.toString().contains('A media ID is required'),
        ),
      ),
    );
    expect(await drafts(), before);
  });

  testWidgets('disposing the editor releases only its own draft', (
    tester,
  ) async {
    final edited = await runNative(
      tester,
      () => rust_mediafiles.getMediaFile(
        id: 'edited',
        transaction: currentDatabaseSession(),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ShareImageEditorView(
          sharedFromGallery: false,
          mediaFileService: MediaFileService(edited!),
        ),
      ),
    );
    // Cleanup must also be safe when the source image is missing.
    await tester.pump();
    expect(find.byType(ShareImageEditorView), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
    expect(await runNative(tester, drafts), [
      ('another-draft', 1),
      ('edited', 0),
      ('finished', 0),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a recording that cannot be opened closes the editor', (
    tester,
  ) async {
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _BrokenPlayer();
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final recorded = await runNative(tester, () async {
      await testDatabase.customStatement(
        "INSERT INTO media_files(media_id, type, is_draft_media) VALUES ('recorded', 'video', 1)",
      );
      return rust_mediafiles.getMediaFile(
        id: 'recorded',
        transaction: currentDatabaseSession(),
      );
    });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('camera')),
      ),
    );
    navigator.currentState!.push(
      PageRouteBuilder<bool>(
        pageBuilder: (_, _, _) => ShareImageEditorView(
          sharedFromGallery: false,
          mediaFileService: MediaFileService(recorded!),
        ),
      ),
    );
    await pumpNative(
      tester,
      until: () =>
          find.text('Could not load this video.').evaluate().isNotEmpty,
    );
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
    expect(find.byType(ShareImageEditorView), findsNothing);
    expect(find.text('camera'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a send cut off by the background can be repeated', (
    tester,
  ) async {
    api.sendFails = true;
    final edited = await runNative(tester, () async {
      await testDatabase.customStatement(
        "INSERT INTO media_files(media_id, type, is_draft_media) VALUES ('sent', 'gif', 1)",
      );
      return rust_mediafiles.getMediaFile(
        id: 'sent',
        transaction: currentDatabaseSession(),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ShareImageEditorView(
          sharedFromGallery: true,
          mediaFileService: MediaFileService(edited!),
          screenshotImage: ScreenshotImageHelper(
            file: File('assets/images/default_avatar.png'),
          ),
          sendToGroup: _group,
        ),
      ),
    );
    bool sending() =>
        find.byType(EditorBottomBar).evaluate().isEmpty ||
        tester.widget<EditorBottomBar>(find.byType(EditorBottomBar)).isSending;
    await pumpNative(tester, until: () => !sending());
    final dynamic state = tester.state(find.byType(ShareImageEditorView));
    // ignore: avoid_dynamic_calls
    unawaited(state.sendImageToSinglePerson() as Future<void>);
    await pumpNative(tester, until: () => api.sends == 1 && !sending());
    expect(find.text('Send failed'), findsOneWidget);
    expect(find.byType(ShareImageEditorView), findsOneWidget);
    expect(tester.takeException(), isNull);

    api.sendFails = false;
    // ignore: avoid_dynamic_calls
    unawaited(state.sendImageToSinglePerson() as Future<void>);
    await pumpNative(tester, until: () => api.sends == 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets(
    'a damaged image shows recovery controls and retries fresh bytes',
    (
      tester,
    ) async {
      final source = File('${files.path}/damaged.png')
        ..writeAsBytesSync([0, 1, 2, 3]);
      final edited = await runNative(
        tester,
        () => rust_mediafiles.getMediaFile(
          id: 'edited',
          transaction: currentDatabaseSession(),
        ),
      );
      final media = MediaFileService(edited!);
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ShareImageEditorView(
            sharedFromGallery: true,
            mediaFileService: media,
            screenshotImage: ScreenshotImageHelper(file: source),
          ),
        ),
      );
      await pumpNative(
        tester,
        until: () => find.text('Try again').evaluate().isNotEmpty,
      );
      expect(find.text('Could not load this image.'), findsOneWidget);
      expect(find.byType(EditorBottomBar), findsNothing);
      expect(media.originalPath.existsSync(), isFalse);
      expect(tester.takeException(), isNull);

      final valid = File('assets/images/default_avatar.png').readAsBytesSync();
      source.writeAsBytesSync(valid);
      await tester.tap(find.text('Try again'));
      await pumpNative(
        tester,
        until: () =>
            find.byType(EditorBottomBar).evaluate().isNotEmpty &&
            !tester
                .widget<EditorBottomBar>(find.byType(EditorBottomBar))
                .isSending,
      );
      expect(find.text('Could not load this image.'), findsNothing);
      expect(media.originalPath.readAsBytesSync(), valid);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpNative(tester, until: () => api.updateFinished.isCompleted);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('closing before image bytes arrive does not persist a draft', (
    tester,
  ) async {
    final bytes = Completer<Uint8List>();
    final edited = await runNative(
      tester,
      () => rust_mediafiles.getMediaFile(
        id: 'edited',
        transaction: currentDatabaseSession(),
      ),
    );
    final media = MediaFileService(edited!);
    final before = media.originalPath.existsSync()
        ? media.originalPath.readAsBytesSync()
        : null;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ShareImageEditorView(
          sharedFromGallery: true,
          mediaFileService: media,
          screenshotImage: ScreenshotImageHelper(
            imageBytesFuture: bytes.future,
          ),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    bytes.complete(File('assets/images/default_avatar.png').readAsBytesSync());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
    await tester.pump(const Duration(seconds: 1));
    expect(
      media.originalPath.existsSync()
          ? media.originalPath.readAsBytesSync()
          : null,
      before,
    );
    expect(tester.takeException(), isNull);
  });

  /// Width of the PNG the editor wrote, read from its header.
  int pngWidth(File file) {
    final bytes = file.readAsBytesSync();
    return ByteData.sublistView(bytes, 16, 20).getUint32(0);
  }

  Future<MediaFileService> imageDraft(WidgetTester tester, String id) async {
    await runNative(
      tester,
      () => testDatabase.customStatement(
        "INSERT INTO media_files(media_id, type, is_draft_media) VALUES ('$id', 'image', 1)",
      ),
    );
    final row = await runNative(
      tester,
      () => rust_mediafiles.getMediaFile(
        id: id,
        transaction: currentDatabaseSession(),
      ),
    );
    return MediaFileService(row!);
  }

  Future<void> openEditor(
    WidgetTester tester,
    MediaFileService media,
    ScreenshotImageHelper screenshot,
    Future<ScreenshotImageHelper?>? hqImage, {
    ScreenshotImageHelper? dualCameraInset,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ShareImageEditorView(
          sharedFromGallery: false,
          mediaFileService: media,
          screenshotImage: screenshot,
          hqImage: hqImage,
          dualCameraInset: dualCameraInset,
        ),
      ),
    );
    await pumpNative(
      tester,
      until: () =>
          find.byType(EditorBottomBar).evaluate().isNotEmpty &&
          !tester
              .widget<EditorBottomBar>(find.byType(EditorBottomBar))
              .isSending,
    );
  }

  /// Runs the editor's export, pumping frames and native work until it is
  /// done: the export continues futures started in the test's fake zone.
  Future<ScreenshotImageHelper?> export(WidgetTester tester) async {
    final dynamic state = tester.state(find.byType(ShareImageEditorView));
    ScreenshotImageHelper? exported;
    var done = false;
    unawaited(
      // Exports through the editor's own method on its private state.
      // ignore: avoid_dynamic_calls
      (state.storeImageAsOriginal() as Future<ScreenshotImageHelper?>).then((
        value,
      ) {
        exported = value;
        done = true;
      }),
    );
    await pumpNative(tester, until: () => done);
    return exported;
  }

  testWidgets('an HQ photo replaces the screenshot in the draft and export', (
    tester,
  ) async {
    final media = await imageDraft(tester, 'hq-ready');
    final screenshot = await runNative(
      tester,
      () => createTestImage(width: 18, height: 32, cache: false),
    );
    final photo = await runNative(
      tester,
      () => createTestImage(width: 90, height: 160, cache: false),
    );
    final hq = Completer<ScreenshotImageHelper?>();
    await openEditor(
      tester,
      media,
      ScreenshotImageHelper(image: screenshot),
      hq.future,
    );

    hq.complete(ScreenshotImageHelper(image: photo));
    final exported = await export(tester);

    expect(exported?.image?.width, 90);
    expect(pngWidth(media.originalPath), 90);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
  });

  testWidgets('an HQ photo arriving after an export does not replace it', (
    tester,
  ) async {
    final media = await imageDraft(tester, 'hq-late');
    final screenshot = await runNative(
      tester,
      () => createTestImage(width: 18, height: 32, cache: false),
    );
    final photo = await runNative(
      tester,
      () => createTestImage(width: 90, height: 160, cache: false),
    );
    final hq = Completer<ScreenshotImageHelper?>();
    await openEditor(
      tester,
      media,
      ScreenshotImageHelper(image: screenshot),
      hq.future,
    );

    // The export waits a moment for the photo, then goes out without it.
    final exported = await export(tester);
    expect(exported?.image?.width, 18);

    hq.complete(ScreenshotImageHelper(image: photo));
    await pumpNative(tester);
    await runNative(
      tester,
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );

    expect(pngWidth(media.originalPath), 18);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
  });

  testWidgets('a tap on the dual camera inset swaps it with the photo', (
    tester,
  ) async {
    final media = await imageDraft(tester, 'dual-camera');
    final photo = await runNative(
      tester,
      () => createTestImage(width: 18, height: 32, cache: false),
    );
    final selfie = await runNative(
      tester,
      () => createTestImage(width: 90, height: 160, cache: false),
    );
    await openEditor(
      tester,
      media,
      ScreenshotImageHelper(image: photo),
      null,
      dualCameraInset: ScreenshotImageHelper(image: selfie),
    );

    RawImage inset() => tester.widget<RawImage>(
      find.descendant(
        of: find.byType(StickerLayer),
        matching: find.byType(RawImage),
      ),
    );
    expect(inset().image, same(selfie));

    await tester.tap(find.byType(StickerLayer));
    await tester.pump(const Duration(milliseconds: 300));
    await pumpNative(tester);

    expect(inset().image, same(photo));
    // The draft keeps the photo that is now in the background.
    await pumpNative(
      tester,
      until: () {
        // Read once: the draft may be rewritten between two reads.
        if (!media.originalPath.existsSync()) return false;
        final bytes = media.originalPath.readAsBytesSync();
        return bytes.length >= 24 &&
            ByteData.sublistView(bytes, 16, 20).getUint32(0) == 90;
      },
    );
    // The export bakes the inset into the picture.
    final exported = await export(tester);
    expect(exported?.image, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNative(tester, until: () => api.updateFinished.isCompleted);
  });
}

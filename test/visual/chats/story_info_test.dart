import 'dart:io';

import 'package:clock/clock.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/components/story_strip.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/my_icon_button.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/chats/media_viewer.view.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/own_story_bottom_bar.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_viewers.bottom_sheet.dart';
import 'package:twonly/src/visual/views/settings/profile/own_story_strip.comp.dart';

import '../../helpers/icon_finder.dart';
import '../../helpers/native_database.dart';
import '../../mocks/purchases.dart';
import '../../mocks/user_config.dart';

class _StoryApi extends NativeTestApi {
  final deleted = <String>[];

  @override
  Future<String?> crateBridgeApiRustApiEnsureAvatarPng({
    required int contactId,
  }) async => File('assets/images/default_avatar.png').absolute.path;

  @override
  Future<void> crateBridgeStoriesDeleteStoryItem({
    required String mediaId,
  }) async {
    deleted.add(mediaId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _StoryApi();
  late TestDatabase database;
  late Directory directory;
  late MediaFile media;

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
    api.deleted.clear();
    directory = await Directory.systemTemp.createTemp('story-info-');
    AppEnvironment.initTesting(customSupportDir: directory.path);
    database = await TestDatabase.create();

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final statement in [
      "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'Opened friend', 1), (8, 'Received friend', 1), (9, 'Pending friend', 1)",
      "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('a', 'A', 1), ('b', 'B', 1), ('c', 'C', 1)",
      "INSERT INTO group_members(group_id, contact_id) VALUES ('a', 7), ('b', 8), ('c', 9)",
      "INSERT INTO media_files(media_id, type, upload_state) VALUES ('story', 'image', 'preprocessing')",
      "INSERT INTO messages(message_id, group_id, type, media_id, is_story) VALUES ('s7', 'a', 'media', 'story', 1), ('s8', 'b', 'media', 'story', 1), ('s9', 'c', 'media', 'story', 1)",
      "INSERT INTO message_actions(message_id, contact_id, type, action_at) VALUES ('s7', 7, 'openedAt', $now), ('s8', 8, 'ackByUserAt', $now)",
    ]) {
      await database.customStatement(statement);
    }
    media = (await rust_mediafiles.getMediaFile(
      id: 'story',
      transaction: currentDatabaseSession(),
    ))!;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('eu.twonly/screen_protection'),
          (_) async => null,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('eu.twonly/screen_protection'),
          null,
        );

    await locator.reset();
    await directory.delete(recursive: true);
    AppEnvironment.initTesting();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    SubscriptionPlan plan = SubscriptionPlan.Free,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<PurchasesProvider>.value(
        value: FakePurchases(plan),
        child: MaterialApp(
          theme: lightTheme,
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('story info lists only who opened it', (tester) async {
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    expect(find.text('1 view'), findsOneWidget);
    expect(find.text('Opened friend'), findsOneWidget);
    expect(find.text('Received friend'), findsNothing);
    expect(find.text('Pending friend'), findsNothing);
    expect(find.textContaining('Today at'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('profile stories use their deadline even after the first day', (
    tester,
  ) async {
    var now = DateTime.now();
    final posted = now.subtract(const Duration(days: 2));
    final deadline = now.add(const Duration(minutes: 1));
    await runNative(
      tester,
      () => database.customStatement(
        'UPDATE messages SET created_at = ?, additional_message_data = ?',
        [
          posted.millisecondsSinceEpoch ~/ 1000,
          AdditionalMessageData(
            storyExpiresAtMs: Int64(deadline.millisecondsSinceEpoch),
          ).writeToBuffer(),
        ],
      ),
    );
    await withClock(Clock(() => now), () async {
      await pump(tester, const OwnStoryStrip());
      expect(
        tester.widget<StoryStrip>(find.byType(StoryStrip)).items,
        hasLength(1),
      );
      now = deadline.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 61));
      expect(tester.widget<StoryStrip>(find.byType(StoryStrip)).items, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'developers see received and pending recipients on a narrow screen',
    (tester) async {
      userService.currentUser.isDeveloper = true;
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pump(tester, StoryViewersBottomSheet(mediaFile: media));
      expect(find.text('Opened friend'), findsOneWidget);
      expect(find.text('Received friend'), findsOneWidget);
      expect(find.text('Pending friend'), findsOneWidget);
      // Opened, then received, then pending.
      final names = ['Opened friend', 'Received friend', 'Pending friend'];
      final tops = [
        for (final name in names) tester.getTopLeft(find.text(name)).dy,
      ];
      expect(tops, [...tops]..sort());
      // Received: everybody but the pending friend. Opened: only one.
      expect(find.text('-'), findsNWidgets(3));
      expect(tester.takeException(), isNull);

      // Receipt updates are shown while the sheet stays open.
      await tester.runAsync(
        () => database.customUpdate(
          "INSERT INTO message_actions(message_id, contact_id, type) VALUES ('s9', 9, 'ackByUserAt')",
        ),
      );
      await settle(tester);
      expect(find.text('-'), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('only developers see how many received a sent item', (
    tester,
  ) async {
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    expect(
      find.textContaining('Received by', findRichText: true),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());

    userService.currentUser.isDeveloper = true;
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    // Opening an item also counts as receiving it.
    expect(
      find.textContaining('Received by 2 of 3', findRichText: true),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('story info follows the upload until it is out', (tester) async {
    await tester.runAsync(
      () => database.customStatement(
        "DELETE FROM message_actions; UPDATE media_files SET upload_state = 'uploading'",
      ),
    );
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    expect(
      find.textContaining('Uploading', findRichText: true),
      findsOneWidget,
    );

    await tester.runAsync(
      () => database.customUpdate(
        "UPDATE media_files SET upload_state = 'uploadLimitReached'",
      ),
    );
    await settle(tester);
    expect(
      find.textContaining('Upload limit reached', findRichText: true),
      findsOneWidget,
    );

    await tester.runAsync(
      () => database.customUpdate(
        "UPDATE media_files SET upload_state = 'uploaded'",
      ),
    );
    await settle(tester);
    // Once the server has it, there is nothing left to wait for.
    expect(find.textContaining('Upload', findRichText: true), findsNothing);
    expect(find.textContaining('Sent', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paid plan sees its story stopped by full upload storage', (
    tester,
  ) async {
    await tester.runAsync(
      () => database.customStatement(
        'DELETE FROM message_actions; '
        "UPDATE media_files SET upload_state = 'uploadLimitReached'",
      ),
    );
    await pump(
      tester,
      StoryViewersBottomSheet(mediaFile: media),
      plan: SubscriptionPlan.Pro,
    );
    expect(
      find.textContaining('Upload storage full', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Upload limit reached', findRichText: true),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the viewer toolbar shows the upload, then the receipts', (
    tester,
  ) async {
    await tester.runAsync(
      () => database.customStatement(
        "DELETE FROM message_actions; UPDATE media_files SET upload_state = 'uploading'",
      ),
    );
    await pump(
      tester,
      OwnStoryBottomBar(mediaFile: media, onDeleted: () async {}),
    );
    expect(
      find.descendant(
        of: find.byType(MyIconButton).first,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await tester.runAsync(
      () => database.customStatement(
        "UPDATE media_files SET upload_state = 'uploaded'; INSERT INTO message_actions(message_id, contact_id, type, action_at) VALUES ('s7', 7, 'openedAt', $now), ('s8', 8, 'ackByUserAt', $now)",
      ),
    );
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // The status button goes once the server has the item; the views stay.
    expect(find.text('2/3'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(find.byType(MyIconButton), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());

    userService.currentUser.isDeveloper = true;
    await pump(
      tester,
      OwnStoryBottomBar(mediaFile: media, onDeleted: () async {}),
    );
    expect(find.text('2/3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reactions to the story show next to who sent them', (
    tester,
  ) async {
    await tester.runAsync(
      () => database.customStatement(
        "INSERT INTO reactions(message_id, emoji, sender_id) VALUES ('s7', '🔥', 7), ('s7', '😂', 7)",
      ),
    );
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    final row = find.byKey(const ValueKey('reactions-s7'));
    expect(row, findsOneWidget);
    expect(tester.widget<Text>(row).data, contains('🔥'));
    expect(tester.widget<Text>(row).data, contains('😂'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the viewer toolbar shows reactions only once there are some', (
    tester,
  ) async {
    await pump(
      tester,
      OwnStoryBottomBar(mediaFile: media, onDeleted: () async {}),
    );
    final reactions = find.byKey(const ValueKey('own-story-reactions'));
    expect(reactions, findsNothing);

    await tester.runAsync(
      () => database.customStatement(
        "INSERT INTO reactions(message_id, emoji, sender_id) VALUES ('s7', '🔥', 7), ('s8', '🔥', 8), ('s8', '😂', 8)",
      ),
    );
    await settle(tester);
    expect(reactions, findsOneWidget);
    // The most used emoji first, then how many reactions came in.
    expect(find.text('🔥😂 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the profile story shows the reactions on its preview', (
    tester,
  ) async {
    await pump(tester, const OwnStoryStrip());
    final badge = find.byKey(const ValueKey('story-reactions-badge'));
    expect(badge, findsNothing);

    await tester.runAsync(
      () => database.customStatement(
        "INSERT INTO reactions(message_id, emoji, sender_id) VALUES ('s7', '😂', 7), ('s8', '🔥', 8), ('s7', '🔥', 7)",
      ),
    );
    await settle(tester);
    expect(badge, findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.text('🔥😂 3')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('story info can be pulled up and asks to show the item', (
    tester,
  ) async {
    bool? showAgain;
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              showAgain = await showStoryViewers(context, media),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.pumpAndSettle();

    // Pulled by its header, the sheet grows instead of only shrinking.
    final title = find.text('1 view');
    final before = tester.getTopLeft(title).dy;
    await tester.drag(title, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title).dy, lessThan(before - 150));

    await tester.tap(find.byTooltip('Show again'));
    await tester.pumpAndSettle();
    expect(showAgain, isTrue);
    expect(find.byType(StoryViewersBottomSheet), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unfinished story can be deleted from its info', (
    tester,
  ) async {
    await pump(tester, StoryViewersBottomSheet(mediaFile: media));
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete story?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleted, ['story']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the viewer toolbar saves the own story item again', (
    tester,
  ) async {
    var saves = 0;
    Widget bar({bool saving = false, bool saved = false}) => OwnStoryBottomBar(
      mediaFile: media,
      onDeleted: () async {},
      onSave: () => saves++,
      saving: saving,
      saved: saved,
    );
    final save = find.byKey(const ValueKey('own-story-save'));

    await pump(tester, bar());
    expect(
      find.descendant(of: save, matching: findMyIcon(MyIcons.save)),
      findsOneWidget,
    );
    await tester.tap(save);
    expect(saves, 1);

    // A running save cannot be started twice.
    await pump(tester, bar(saving: true));
    expect(
      find.descendant(
        of: save,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    await tester.tap(save);
    expect(saves, 1);

    await pump(tester, bar(saved: true));
    expect(findMyIcon(MyIcons.check), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unfinished story can be deleted from the viewer toolbar', (
    tester,
  ) async {
    var deleted = false;
    await pump(
      tester,
      OwnStoryBottomBar(
        mediaFile: media,
        onDeleted: () async {
          deleted = true;
        },
      ),
    );
    await tester.tap(find.byType(MyIconButton).last);
    await tester.pumpAndSettle();
    expect(find.text('Delete story?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleted, ['story']);
    expect(deleted, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a sent story stays deletable when upload finishes with the viewer open',
    (tester) async {
      await tester.runAsync(() async {
        await database.customUpdate(
          "UPDATE media_files SET upload_state = 'backgroundUploadTaskStarted' WHERE media_id = 'story'",
        );
        final localMedia = MediaFileService(media);
        await File(
          'assets/images/default_avatar.png',
        ).copy(localMedia.tempPath.path);
      });
      await pump(tester, const MediaViewerView.story(StorySource.own()));
      await pumpNative(
        tester,
        until: () => find.byType(OwnStoryBottomBar).evaluate().isNotEmpty,
      );
      expect(find.byType(OwnStoryBottomBar), findsOneWidget);

      await tester.runAsync(
        () => database.customUpdate(
          "UPDATE media_files SET upload_state = 'uploaded' WHERE media_id = 'story'",
        ),
      );
      await settle(tester);
      await tester.tap(find.byType(MyIconButton).last);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Delete story?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(api.deleted, ['story']);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

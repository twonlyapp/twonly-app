import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/components/story_preview.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_list_components/story_bubble_strip.comp.dart';

import '../../helpers/native_database.dart';

void main() {
  late TestDatabase database;
  late Directory support;
  late MediaFile media;

  setUp(() async {
    support = Directory.systemTemp.createTempSync('story_bubbles_test');
    AppEnvironment.initTesting(customSupportDir: support.path);
    database = await TestDatabase.create();
    await database.customStatement(
      "INSERT INTO media_files(media_id, type) VALUES ('story', 'image')",
    );
    media = (await rust_mediafiles.getMediaFile(
      id: 'story',
      transaction: currentDatabaseSession(),
    ))!;
  });

  tearDown(() async {
    support.deleteSync(recursive: true);
  });

  StoryItem story({
    required int senderId,
    required String messageId,
    required DateTime postedAt,
    bool seen = false,
  }) => StoryItem(
    message: StoredMessage(
      groupId: 'group-$senderId',
      messageId: messageId,
      senderId: senderId,
      type: 'media',
      mediaId: media.mediaId,
      mediaStored: false,
      mediaReopened: false,
      isDeletedFromSender: false,
      isWidgetMedia: false,
      isStory: true,
      openedAtSeconds: databaseNullableSeconds(
        seen ? postedAt.add(const Duration(minutes: 1)) : null,
      ),
      createdAtSeconds: databaseSeconds(postedAt),
    ),
    mediaFile: media,
  );

  test('only active unseen contacts get a bubble', () {
    final now = DateTime(2026, 10, 6, 12);
    final items = buildStoryBubbleItems(
      stories: [
        story(
          senderId: 1,
          messageId: 'first-old',
          postedAt: now.subtract(const Duration(hours: 2)),
        ),
        story(
          senderId: 1,
          messageId: 'first-new',
          postedAt: now.subtract(const Duration(hours: 1)),
        ),
        story(
          senderId: 2,
          messageId: 'second',
          postedAt: now.subtract(const Duration(minutes: 30)),
        ),
        story(
          senderId: 3,
          messageId: 'opened',
          postedAt: now.subtract(const Duration(minutes: 10)),
          seen: true,
        ),
        story(
          senderId: 4,
          messageId: 'expired',
          postedAt: now.subtract(const Duration(hours: 25)),
        ),
      ],
      labelFor: (story) => 'Contact ${story.senderId}',
      now: now,
    );

    expect(items.map((item) => item.story.message.messageId), [
      'second',
      'first-old',
    ]);
    expect(items.map((item) => item.label), ['Contact 2', 'Contact 1']);
  });

  test('seen stories stay, after the unseen ones, when asked to', () {
    final now = DateTime(2026, 10, 6, 12);
    final items = buildStoryBubbleItems(
      stories: [
        story(
          senderId: 1,
          messageId: 'unseen',
          postedAt: now.subtract(const Duration(hours: 2)),
        ),
        story(
          senderId: 2,
          messageId: 'partly-seen',
          postedAt: now.subtract(const Duration(hours: 3)),
          seen: true,
        ),
        story(
          senderId: 2,
          messageId: 'partly-unseen',
          postedAt: now.subtract(const Duration(hours: 1)),
        ),
        story(
          senderId: 3,
          messageId: 'seen-old',
          postedAt: now.subtract(const Duration(hours: 4)),
          seen: true,
        ),
        story(
          senderId: 3,
          messageId: 'seen-new',
          postedAt: now.subtract(const Duration(minutes: 5)),
          seen: true,
        ),
        story(
          senderId: 4,
          messageId: 'seen-expired',
          postedAt: now.subtract(const Duration(hours: 25)),
          seen: true,
        ),
      ],
      labelFor: (story) => 'Contact ${story.senderId}',
      includeSeen: true,
      now: now,
    );

    expect(items.map((item) => item.story.message.messageId), [
      'partly-unseen',
      'unseen',
      'seen-old',
    ]);
    expect(items.map((item) => item.preview.message.messageId), [
      'partly-unseen',
      'unseen',
      'seen-new',
    ]);
    expect(items.map((item) => item.seen), [false, false, true]);
  });

  testWidgets('shows a circular preview with remaining-time progress', (
    tester,
  ) async {
    final now = DateTime(2026, 10, 6, 12);
    final item = StoryBubbleItem(
      story: story(
        senderId: 1,
        messageId: 'half-life',
        postedAt: now.subtract(const Duration(hours: 12)),
      ),
      label: 'Anna',
    );
    StoryBubbleItem? tapped;

    await withClock(Clock.fixed(now), () async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StoryBubbleStrip(
              items: [item],
              onTap: (item) => tapped = item,
            ),
          ),
        ),
      );

      expect(find.text('Anna'), findsOneWidget);
      expect(
        tester.widget<StoryPreview>(find.byType(StoryPreview)).circle,
        true,
      );
      final progress = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(progress.value, closeTo(0.5, 0.001));
      expect(
        tester.getSize(find.byType(CircularProgressIndicator)),
        const Size.square(64),
      );
      expect(progress.strokeWidth, 1.5);

      await tester.tap(find.byKey(const ValueKey(1)));
      expect(tapped, same(item));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the map remains the first bubble even without unseen stories', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StoryBubbleStrip(
            items: const [],
            onTap: (_) {},
            onMapTap: () => opened = true,
          ),
        ),
      ),
    );
    expect(find.text('Story map'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('story-map-bubble')));
    expect(opened, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the own story bubble spins while an item uploads', (
    tester,
  ) async {
    final now = clock.now();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StoryBubbleStrip(
            items: const [],
            ownStory: OwnStoryItem(
              mediaFile: media,
              postedAt: now,
              recipientCount: 1,
              viewerCount: 0,
            ),
            ownStoryStatus: const OwnStoryStatus(
              phase: OwnStoryPhase.uploading,
            ),
            onTap: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Uploading'), findsOneWidget);
    expect(find.text('My story'), findsNothing);
    final ring = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byKey(const ValueKey('own-story-bubble')),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(ring.value, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the own story follows the map and is drawn as seen', (
    tester,
  ) async {
    final now = clock.now();
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StoryBubbleStrip(
            items: [
              StoryBubbleItem(
                story: story(
                  senderId: 1,
                  messageId: 'contact',
                  postedAt: now.subtract(const Duration(hours: 1)),
                ),
                label: 'Alice',
              ),
            ],
            ownStory: OwnStoryItem(
              mediaFile: media,
              postedAt: now.subtract(const Duration(hours: 2)),
              recipientCount: 1,
              viewerCount: 0,
            ),
            onOwnStoryTap: () => opened = true,
            onTap: (_) {},
            onMapTap: () {},
          ),
        ),
      ),
    );
    final own = find.byKey(const ValueKey('own-story-bubble'));
    expect(find.text('My story'), findsOneWidget);
    // The map first, then the own story, then the contacts.
    final x = [
      tester.getTopLeft(find.byKey(const ValueKey('story-map-bubble'))).dx,
      tester.getTopLeft(own).dx,
      tester.getTopLeft(find.byKey(const ValueKey(1))).dx,
    ];
    expect(x, [...x]..sort());
    expect(
      tester
          .widget<StoryPreview>(
            find.descendant(of: own, matching: find.byType(StoryPreview)),
          )
          .faded,
      isTrue,
    );
    await tester.tap(own);
    expect(opened, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}

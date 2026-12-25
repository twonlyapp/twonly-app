import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/chat_design.model.dart';
import 'package:twonly/src/services/chat_design.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_design.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_design.view.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/chat_text_entry.dart';

import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

const _blue = Color(0xFF3A76F0);

Future<Group> _group(String id) async => (await rust_groups.getGroup(
  id: id,
  transaction: currentDatabaseSession(),
))!;

Widget _router(Widget home) => MaterialApp.router(
  theme: lightTheme,
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  routerConfig: GoRouter(
    initialLocation: '/design',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: Text('chat')),
        routes: [GoRoute(path: 'design', builder: (_, _) => home)],
      ),
      GoRoute(
        path: Routes.settingsSubscription,
        builder: (_, _) => const Scaffold(body: Text('subscription page')),
      ),
    ],
  ),
);

Finder _swatch(String row, String label) => find.descendant(
  of: find.byKey(ValueKey('chat_design_$row')),
  matching: find.bySemanticsLabel(label),
);

Color _bubble(WidgetTester tester, int index) => tester
    .widget<ChatTextEntry>(find.byType(ChatTextEntry).at(index))
    .info
    .color;

void main() {
  late Directory support;

  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);

  setUp(() async {
    support = Directory.systemTemp.createTempSync('twonly-chat-design-');
    AppEnvironment.initTesting(customSupportDir: support.path);
    await TestDatabase.create();
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    await UserService.save(
      testUserConfig(
        userId: 1,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: 'Pro',
        currentSetupPage: null,
        appVersion: 192,
      ),
    );
    for (final id in ['a', 'b']) {
      await rust_groups.upsertGroup(
        patch: GroupPatch(groupId: id, groupName: id, isDirectChat: true),
        transaction: currentDatabaseSession(),
      );
    }
  });
  tearDown(() async {
    await locator.reset();
    support.deleteSync(recursive: true);
  });

  group('ChatDesign', () {
    test('reads back what it wrote', () {
      const designs = [
        ChatDesign(sentBubble: _blue, receivedBubble: Color(0xFF000000)),
        ChatDesign(preset: ChatBackgroundPreset.ocean),
        ChatDesign(image: 'image.jpg', blurImage: true),
      ];
      for (final design in designs) {
        expect(ChatDesign.parse(design.toJson()), design);
      }
      expect(const ChatDesign().toJson(), isNull);
    });

    test('falls back to the default for what it cannot read', () {
      for (final json in [
        null,
        'no json',
        '[]',
        '{"preset":"gone","sentBubble":"red"}',
        '{"image":"../user.json"}',
      ]) {
        expect(ChatDesign.parse(json).isDefault, isTrue, reason: json);
      }
    });
  });

  test('images are copied per chat and removed once unused', () async {
    final picked = File(p.join(support.path, 'picked.jpg'))
      ..writeAsBytesSync([1, 2, 3]);
    const design = ChatDesign(image: 'picked.jpg', blurImage: true);
    await ChatDesignService.save('a', design, newImage: picked.path);
    await ChatDesignService.save('b', design, newImage: picked.path);

    final a = ChatDesign.parse((await _group('a')).chatDesign);
    final b = ChatDesign.parse((await _group('b')).chatDesign);
    expect(a.image, isNot(b.image));
    expect(a.blurImage, isTrue);
    expect(ChatDesignService.imageFile(a.image!).readAsBytesSync(), [1, 2, 3]);

    await ChatDesignService.save(
      'a',
      const ChatDesign(preset: ChatBackgroundPreset.sky),
    );
    expect(ChatDesignService.imageFile(a.image!).existsSync(), isFalse);
    expect(ChatDesignService.imageFile(b.image!).existsSync(), isTrue);
    expect(picked.existsSync(), isTrue);
  });

  testWidgets('choices show in the preview and only applying saves them', (
    tester,
  ) async {
    final group = await runNative(tester, () => _group('a'));
    await tester.pumpWidget(_router(ChatDesignView(group: group)));
    await tester.pumpAndSettle();
    // The received message comes first, then the sent one.
    final received = _bubble(tester, 0);

    await tester.tap(_swatch('sent', 'Your bubbles 2'));
    await tester.pump();
    expect(_bubble(tester, 1), _blue);
    expect(_bubble(tester, 0), received);
    await tester.tap(_swatch('background', 'Background 1'));
    await tester.pump();
    expect(
      tester.widget<ChatBackground>(find.byType(ChatBackground)).design.preset,
      ChatBackgroundPreset.blush,
    );
    expect(
      (await runNative(tester, () => _group('a'))).chatDesign,
      isNull,
    );

    await tester.tap(find.widgetWithText(MyButton, 'Apply to this chat'));
    await pumpNative(
      tester,
      until: () => find.text('chat').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    final saved = await runNative(tester, () => _group('a'));
    expect(
      ChatDesign.parse(saved.chatDesign),
      const ChatDesign(sentBubble: _blue, preset: ChatBackgroundPreset.blush),
    );
    // The other chat keeps its own look.
    expect((await runNative(tester, () => _group('b'))).chatDesign, isNull);
  });

  testWidgets('without a paid plan it previews, offers plans and resets', (
    tester,
  ) async {
    await runNative(
      tester,
      () => ChatDesignService.save('a', const ChatDesign(sentBubble: _blue)),
    );
    final group = await runNative(tester, () => _group('a'));
    late Color bubble;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: GroupChatDesign(
          group: group,
          builder: (_, design) => ChatDesignTheme(
            design: design,
            child: Builder(
              builder: (context) {
                bubble = context.appColor(AppColor.chatBubbleSent);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    expect(bubble, _blue);
    // The chat on screen drops the design together with the plan.
    await runNative(
      tester,
      () => UserService.update((user) => user.subscriptionPlan = 'Free'),
    );
    await tester.pump();
    expect(bubble, AppColor.chatBubbleSent.light);

    await tester.pumpWidget(_router(ChatDesignView(group: group)));
    await tester.pumpAndSettle();
    await tester.tap(_swatch('background', 'Background 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(MyButton, 'Apply to this chat'));
    await tester.pumpAndSettle();
    expect(find.text('subscription page'), findsOneWidget);
    expect(await runNative(tester, () => _group('a')), group);

    await tester.pumpWidget(
      _router(ChatDesignView(key: UniqueKey(), group: group)),
    );
    await tester.pumpAndSettle();
    await tester.tap(_swatch('sent', 'Default'));
    await tester.pump();
    await tester.tap(find.widgetWithText(MyButton, 'Apply to this chat'));
    await pumpNative(
      tester,
      until: () => find.text('chat').evaluate().isNotEmpty,
    );
    expect((await runNative(tester, () => _group('a'))).chatDesign, isNull);
  });

  testWidgets('the checkbox blurs the image in the preview', (tester) async {
    await runNative(tester, () async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(_blue, BlendMode.src);
      final image = await recorder.endRecording().toImage(40, 80);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(p.join(support.path, 'picked.png'))
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
      await ChatDesignService.save(
        'a',
        const ChatDesign(image: 'picked.png'),
        newImage: file.path,
      );
    });
    final group = await runNative(tester, () => _group('a'));
    await tester.pumpWidget(_router(ChatDesignView(group: group)));
    await tester.pumpAndSettle();
    final background = find.byType(ChatBackground);
    Finder raw() =>
        find.descendant(of: background, matching: find.byType(RawImage));
    expect(
      find.descendant(of: background, matching: find.byType(Image)),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Blur image'));
    await tester.tap(find.text('Blur image'));
    await pumpNative(
      tester,
      until: () =>
          raw().evaluate().isNotEmpty &&
          find
              .descendant(of: background, matching: find.byType(Image))
              .evaluate()
              .isEmpty &&
          tester.widget<RawImage>(raw()).image != null,
    );
  });
}

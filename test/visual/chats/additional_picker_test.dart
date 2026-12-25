import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/stickers.dart' as rust_stickers;
import 'package:twonly/core/bridge/webxdc.dart' show WebxdcStoreApp;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/components/emoji_picker/emoji_picker.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages.view.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/share_additional.bottom_sheet.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_input.dart';
import 'package:twonly/src/visual/views/shared/select_contacts.view.dart';

import '../../helpers/icon_finder.dart';
import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

class _PickerApi extends NativeTestApi {
  @override
  Stream<List<String>> crateBridgeWrapperAppDatabaseRustAppDatabaseChanges({
    required DatabaseWatch control,
  }) => const Stream.empty();

  @override
  Future<FlameState> crateBridgeGroupsFlameState({
    required String groupId,
  }) async =>
      const FlameState(counter: 0, isExpiring: false, isBestFriend: false);

  @override
  Future<List<String>> crateBridgeApiRustApiClearConversationNotifications({
    required String conversationId,
  }) async => [];

  // The + panel shows its Apps entry only when the store offers an app.
  @override
  Future<List<WebxdcStoreApp>> crateBridgeWebxdcCatalog({
    required String groupId,
    required List<String> languages,
  }) async => const [
    WebxdcStoreApp(
      appId: 'app',
      version: 1,
      name: 'App',
      bundleBytes: 0,
      proOnly: false,
      oneTime: false,
    ),
  ];

  // The panel refreshes a stale catalog from the server; tests stay offline.
  @override
  Future<void> crateBridgeWebxdcRefreshCatalog() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Group group;

  setUpAll(() async {
    AppEnvironment.initTesting();
    await initializeNativeDatabase(api: _PickerApi());
  });
  tearDownAll(RustLib.dispose);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await locator.reset();
    await TestDatabase.create();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 1,
      username: 'me',
      displayName: 'Me',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 180,
    )..typingIndicators = false;
    await rust_groups.upsertGroup(
      patch: const GroupPatch(
        groupId: 'chat',
        groupName: 'Chat',
        isDirectChat: true,
      ),
      transaction: currentDatabaseSession(),
    );
    group = (await rust_groups.getGroup(
      id: 'chat',
      transaction: currentDatabaseSession(),
    ))!;
  });

  tearDown(() async {
    await locator.reset();
  });

  Future<void> flush(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<void> openChat(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsChangeProvider>(
        create: (_) => SettingsChangeProvider()..loadSettings(),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChatMessagesView('chat', initialGroup: group),
        ),
      ),
    );
    await flush(tester);
  }

  Future<void> closeChat(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await flush(tester);
  }

  testWidgets('add toggles an inline panel below the composer', (tester) async {
    await openChat(tester);
    final originalInputTop = tester.getTopLeft(find.byType(TextField)).dy;
    await tester.tap(findMyIcon(MyIcons.add));
    await tester.pump();
    // Lets the panel's catalog check land and show the Apps entry, and the
    // panel finish rising.
    await tester.pump(const Duration(milliseconds: 500));

    final panel = find.byType(ShareAdditionalView);
    expect(panel, findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(
      find.descendant(of: find.byType(MessageInput), matching: panel),
      findsOneWidget,
    );
    expect(findMyIcon(MyIcons.add), findsOneWidget);
    expect(findMyIcon(MyIcons.appsRounded), findsOneWidget);
    expect(findMyIcon(MyIcons.locationOnOutlined), findsOneWidget);
    // As tall as the emoji picker, which takes 300 until it has seen the
    // keyboard.
    expect(tester.getSize(panel).height, 300);
    expect(
      tester.getTopLeft(find.byType(TextField)).dy,
      originalInputTop - 300,
    );
    expect(
      tester.getTopLeft(panel).dy,
      greaterThan(tester.getBottomLeft(find.byType(TextField)).dy),
    );
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).resizeToAvoidBottomInset,
      isFalse,
    );

    // The layout stays stable while the system keyboard is disappearing.
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    expect(
      tester.getTopLeft(find.byType(TextField)).dy,
      originalInputTop - 300,
    );
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();

    await tester.tap(findMyIcon(MyIcons.add));
    await tester.pump();
    // Sinks back down instead of vanishing at once.
    expect(panel, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(panel, findsNothing);
    expect(tester.getTopLeft(find.byType(TextField)).dy, originalInputTop);
    expect(tester.takeException(), isNull);
    await closeChat(tester);
  });

  testWidgets('the add menu expands by its handle and resets on close', (
    tester,
  ) async {
    await openChat(tester);
    final add = findMyIcon(MyIcons.add);
    await tester.tap(add);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await flush(tester);

    final panel = find.byType(ShareAdditionalView);
    final handle = find.byKey(const Key('additionalPickerDragHandle'));
    final input = find.byType(TextField);
    final inputTop = tester.getTopLeft(input).dy;
    expect(tester.getTopLeft(handle).dy, tester.getTopLeft(panel).dy);
    await tester.drag(handle, const Offset(0, -250));
    await tester.pump();
    expect(tester.getSize(panel).height, 480);
    expect(tester.getTopLeft(input).dy, inputTop - 180);
    expect(find.byKey(const Key('stickerPickerAddTile')), findsOneWidget);

    await tester.tap(add);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(panel, findsNothing);
    await tester.tap(add);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getSize(panel).height, 300);
    await closeChat(tester);
  });

  testWidgets('add menu expands before scrolling and selects saved stickers', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 24; i++) {
        final image = img.Image(width: 2, height: 2)
          ..setPixelRgb(0, 0, i, 0, 0);
        await rust_stickers.saveSticker(
          webp: img.encodePng(image),
          width: 2,
          height: 2,
          transaction: currentDatabaseSession(),
        );
      }
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ShareAdditionalView(
              group: group,
              initialHeight: 300,
              resizeConfig: const ResizeConfig(
                expandOnScroll: true,
                maxHeight: 480,
              ),
              onStickerSelected: (sticker) =>
                  selected = sticker.metadata.contentHash,
              onDismiss: () {},
            ),
          ),
        ),
      ),
    );
    await flush(tester);
    await flush(tester);
    final panel = find.byType(ShareAdditionalView);
    final handle = find.byKey(const Key('additionalPickerDragHandle'));
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final lang = AppLocalizations.of(tester.element(panel))!;
    final memories = find.text(lang.memoriesEmpty);
    expect(
      tester.getTopLeft(memories).dy,
      greaterThan(tester.getBottomLeft(findMyIcon(MyIcons.accountCircle)).dy),
    );
    expect(find.text(lang.stickers), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('stickerPickerAddTile'))).dy,
      greaterThan(tester.getBottomLeft(memories).dy),
    );
    final gesture = await tester.startGesture(tester.getCenter(memories));
    await gesture.moveBy(const Offset(0, -20));
    await gesture.moveBy(const Offset(0, -80));
    await tester.pump();
    expect(tester.getSize(panel).height, inExclusiveRange(300, 480));
    expect(scroll.offset, 0);
    await gesture.moveBy(const Offset(0, -200));
    await tester.pump();
    expect(tester.getSize(panel).height, 480);
    expect(scroll.offset, greaterThan(0));
    expect(tester.getTopLeft(handle).dy, tester.getTopLeft(panel).dy);
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump();
    expect(scroll.offset, 0);
    expect(tester.getSize(panel).height, lessThan(480));
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.drag(handle, const Offset(0, -240));
    await tester.pump();
    final sticker = find
        .descendant(of: find.byType(SliverGrid), matching: find.byType(InkWell))
        .at(1); // The first tile creates a sticker.
    final key = tester.widget<InkWell>(sticker).key! as ValueKey<String>;
    await tester.tap(sticker);
    expect(selected, key.value);
    await closeChat(tester);
  });

  testWidgets('a held tap focuses the input without a pointer glow', (
    tester,
  ) async {
    await openChat(tester);
    // A finger stays down for a few frames, during which the pill's press
    // animation runs; the text field must survive it to take the tap.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(TextField)),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.moveBy(const Offset(4, 0));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(MessageInput),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is FingerGlowPainter,
        ),
      ),
      findsNothing,
    );
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await closeChat(tester);
  });

  testWidgets('typing folds the camera and microphone away cleanly', (
    tester,
  ) async {
    await openChat(tester);
    await tester.enterText(find.byType(TextField), 'a');
    // Frame by frame through the spring, which swings a little past its
    // end: no frame may lay out a negative width.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
    }
    expect(findMyIcon(MyIcons.send), findsOneWidget);
    await closeChat(tester);
  });

  testWidgets('narrow composer survives reassembly and interrupted folds', (
    tester,
  ) async {
    await openChat(tester);
    tester.view.physicalSize = const Size(320, 700);
    tester.binding.buildOwner!.reassemble(tester.binding.rootElement!);
    await tester.pump();
    for (final text in ['a', '', 'ab', '']) {
      await tester.enterText(find.byType(TextField), text);
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    await closeChat(tester);
  });

  testWidgets('additional panel swaps with emojis and returns to typing', (
    tester,
  ) async {
    await openChat(tester);
    await tester.tap(findMyIcon(MyIcons.add));
    await tester.pump();
    await tester.tap(findMyIcon(MyIcons.tagFaces));
    await tester.pump();
    expect(find.byType(ShareAdditionalView), findsNothing);
    expect(find.byType(EmojiPicker), findsOneWidget);

    await tester.tap(findMyIcon(MyIcons.add));
    await tester.pump();
    expect(find.byType(ShareAdditionalView), findsOneWidget);
    expect(find.byType(EmojiPicker), findsNothing);

    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.byType(ShareAdditionalView), findsNothing);
    expect(
      tester.widget<MessageInput>(find.byType(MessageInput)).panel,
      ChatInputPanel.none,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await closeChat(tester);
  });

  testWidgets('cancelling contact sharing returns to the same chat', (
    tester,
  ) async {
    await openChat(tester);
    await tester.tap(findMyIcon(MyIcons.add));
    await tester.pump();
    // The panel rises from the bottom before its entries can be reached.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(findMyIcon(MyIcons.accountCircle));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await flush(tester);
    expect(find.byType(SelectContactsView), findsOneWidget);

    Navigator.of(tester.element(find.byType(SelectContactsView))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(ChatMessagesView), findsOneWidget);
    expect(find.byType(ShareAdditionalView), findsNothing);
    expect(findMyIcon(MyIcons.add), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeChat(tester);
  });
}

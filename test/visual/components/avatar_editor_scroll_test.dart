import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/core/services/avatars.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/avatar/avatar_editor.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/profile/modify_avatar.view.dart';

import '../../mocks/user_config.dart';

class _AvatarApi implements RustLibApi {
  @override
  Future<CustomAvatarInfo> crateBridgeApiRustApiGetCustomAvatar() async =>
      const CustomAvatarInfo(acceptedContactsOnly: true, sourceRevision: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() => RustLib.initMock(api: _AvatarApi()));
  tearDownAll(RustLib.dispose);
  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 1,
      username: 'me',
      displayName: 'Me',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 100,
    );
  });
  tearDown(locator.reset);

  testWidgets(
    'compact editor keeps category icons small and updates the preview',
    (tester) async {
      tester.view.physicalSize = const Size(360, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ModifyAvatarView(),
        ),
      );
      await tester.pumpAndSettle();
      // MyButton absorbs its child's hit tests and handles taps on the wrapper.
      // The test user has no avatar yet, so the button offers to create one.
      await tester.tapAt(tester.getCenter(find.text('Create avatar')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final customizer = tester.widget<AvatarCustomizer>(
        find.byType(AvatarCustomizer),
      );
      expect(
        tester.getSize(find.byType(AvatarCustomizer)),
        const Size(342, 240),
      );
      final categoryIcons = find.descendant(
        of: find.byType(TabBar),
        matching: find.byType(MyIcon),
      );
      expect(categoryIcons, findsNWidgets(12));
      for (final icon in categoryIcons.evaluate()) {
        expect(tester.getSize(find.byWidget(icon.widget)).height, 24);
      }
      final controller = customizer.controller;
      final initialSvg = controller.preview;
      final option = find
          .descendant(
            of: find.byType(GridView).first,
            matching: find.byType(InkWell),
          )
          .first;
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(
        option,
      );
      await tester.pumpAndSettle();
      expect(controller.preview, isNot(initialSvg));
      await tester.ensureVisible(categoryIcons.at(1));
      await tester.pumpAndSettle();
      await tester.tap(categoryIcons.at(1));
      await tester.pumpAndSettle();
      expect(find.text('Eyes'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Happy'));
      await tester.pumpAndSettle();
      expect(controller.selected(AvatarPart.eyes), Eyes.Happy);
      await tester.ensureVisible(find.byType(AvatarPreview));
      await tester.pumpAndSettle();
      final preview = tester.widget<SvgPicture>(
        find.descendant(
          of: find.byType(AvatarPreview),
          matching: find.byType(SvgPicture),
        ),
      );
      expect(
        preview.bytesLoader,
        SvgStringLoader(controller.preview),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('grouped controls combine colors, headwear and jewelry', (
    tester,
  ) async {
    final controller = AvatarEditorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(child: AvatarCustomizer(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Finder tab(MyIcons icon) =>
        find.byWidgetPredicate((w) => w is MyIcon && w.icon == icon);
    await tap(find.text('Face shape'));
    await tap(find.bySemanticsLabel('Narrow'));
    await tap(tab(MyIcons.eye));
    await tap(find.text('Eye color'));
    await tap(find.bySemanticsLabel('Green'));
    await tap(tab(MyIcons.avatarHair));
    await tap(find.text('Headwear'));
    await tap(find.bySemanticsLabel('BaseballCap'));
    await tap(find.text('Hairstyle'));
    await tap(find.bySemanticsLabel('Long'));
    await tap(tab(MyIcons.avatarGlasses));
    await tap(find.bySemanticsLabel('Round'));
    await tap(find.text('Earrings'));
    await tap(find.bySemanticsLabel('Hoops'));
    await tap(find.text('Piercings'));
    await tap(find.bySemanticsLabel('Septum'));
    expect(controller.selected(AvatarPart.shape), FaceShape.Narrow);
    expect(controller.selected(AvatarPart.eyeColor), EyeColor.Green);
    expect(controller.selected(AvatarPart.hair), HairStyles.Long);
    expect(controller.selected(AvatarPart.headwear), Headwear.BaseballCap);
    expect(controller.selected(AvatarPart.accessories), Accessories.Round);
    expect(controller.selected(AvatarPart.earrings), Earrings.Hoops);
    expect(controller.selected(AvatarPart.piercing), Piercing.Septum);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

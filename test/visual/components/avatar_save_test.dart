import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/user_config.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/avatar/avatar_editor.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';
import 'package:twonly/src/visual/views/settings/profile/modify_avatar.view.dart';

import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

void main() {
  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);
  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    await UserService.save(
      testUserConfig(
        userId: 1,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: 'Free',
        currentSetupPage: null,
        appVersion: 260,
      ),
    );
  });
  tearDown(locator.reset);

  testWidgets('Save persists the preview and Rust renders the profile PNG', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const SvgAvatarEditorView()),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final controller =
        tester
            .widget<AvatarCustomizer>(find.byType(AvatarCustomizer))
            .controller
          ..select(AvatarPart.hair, HairStyles.LongCurly)
          ..select(AvatarPart.hairEffect, HairEffect.Ombre)
          ..select(AvatarPart.headwear, Headwear.BaseballCap)
          ..select(AvatarPart.earrings, Earrings.Hoops)
          ..select(AvatarPart.accessories, Accessories.Round);
    await tester.pumpAndSettle();
    final svg = controller.preview;
    await tester.tapAt(tester.getCenter(find.text('Save')));
    await pumpNative(
      tester,
      until: () => userService.currentUser.avatarCounter == 1,
    );
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    final saved = await runNative(tester, UserConfigApi.load);
    expect(saved!.avatarSvg, svg);
    expect(saved.avatarCounter, 1);
    final path = await runNative(tester, RustApi.currentUserAvatarPath);
    final image = img.decodePng(File(path!).readAsBytesSync())!;
    expect(image.getPixel(132, 130).a, 255);
    expect(image.getPixel(0, 0).a, 0);
  });
}

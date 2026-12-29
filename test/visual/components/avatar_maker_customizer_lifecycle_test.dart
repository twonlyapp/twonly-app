import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/visual/avatar/avatar_editor.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';

void main() {
  testWidgets('detaches from an external controller when disposed', (
    tester,
  ) async {
    final controller = AvatarEditorController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AvatarCustomizer(
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    controller.select(AvatarPart.skin, SkinColors.Black);
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}

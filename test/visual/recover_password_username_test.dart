import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/onboarding/recover_password.view.dart';

void main() {
  Future<Finder> pumpView(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const BackupRecoveryView(),
      ),
    );
    await tester.pump();
    // The username comes before the password field.
    return find.byType(TextField).first;
  }

  String text(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  testWidgets('the username is lowercase while typing', (tester) async {
    final field = await pumpView(tester);

    await tester.enterText(field, 'TestUser');
    await tester.pump();

    expect(text(tester, field), 'testuser');
  });

  testWidgets('a username that grows in lowercase keeps a valid cursor', (
    tester,
  ) async {
    final field = await pumpView(tester);

    // "İ" becomes two characters in lowercase.
    await tester.enterText(field, 'İA');
    await tester.pump();

    final controller = tester.widget<TextField>(field).controller!;
    expect(controller.text, 'İA'.toLowerCase());
    expect(controller.selection.baseOffset, controller.text.length);
  });
}

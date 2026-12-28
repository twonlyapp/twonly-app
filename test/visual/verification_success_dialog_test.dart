import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/components/verification_success_dialog.comp.dart';
import 'package:twonly/src/visual/themes/light.dart';

import '../helpers/native_database.dart';

void main() {
  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);

  Future<void> insertContact({required bool accepted}) async {
    await TestDatabase.create();
    await testDatabase.insert(
      ContactPatch(userId: 7, username: 'alice', accepted: accepted),
    );
  }

  Future<Contact> load() async => (await contacts.getContact(
    id: 7,
    transaction: currentDatabaseSession(),
  ))!;

  Future<Future<VerificationSuccessAction>> open(
    WidgetTester tester, {
    required bool accepted,
    bool offerScanAnother = false,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final contact = await runNative(tester, () async {
      await insertContact(accepted: accepted);
      return load();
    });
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('de'),
        home: Builder(
          builder: (builderContext) {
            context = builderContext;
            return const Scaffold();
          },
        ),
      ),
    );
    final result = VerificationSuccessDialog.show(
      context,
      contact,
      offerChat: true,
      offerScanAnother: offerScanAnother,
    );
    // The badge pulses forever, so the dialog never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    return result;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(VerificationSuccessDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pumpNative(tester);
  }

  testWidgets('the scanner can open the chat, scan again or close', (
    tester,
  ) async {
    final result = await open(tester, accepted: true, offerScanAnother: true);
    expect(tester.takeException(), isNull);
    expect(find.text('alice'), findsOneWidget);
    expect(
      find.text('Du und alice seid jetzt verbunden und verifiziert.'),
      findsOneWidget,
    );
    expect(find.text('Chat öffnen'), findsOneWidget);
    expect(find.text('Schließen'), findsOneWidget);

    expect(
      tester.getCenter(find.text('Weitere Person scannen')).dy,
      tester.getCenter(find.text('Schließen')).dy,
    );

    await tester.tap(find.text('Weitere Person scannen'));
    await close(tester);
    expect(await result, VerificationSuccessAction.scanAnother);
  });

  testWidgets('the scanned user can open the chat or close', (tester) async {
    final result = await open(tester, accepted: true);
    expect(find.text('Weitere Person scannen'), findsNothing);
    expect(find.text('Schließen'), findsOneWidget);

    await tester.tap(find.text('Chat öffnen'));
    await close(tester);
    expect(await result, VerificationSuccessAction.openChat);
  });

  testWidgets('a verified but unconnected contact offers no chat', (
    tester,
  ) async {
    final result = await open(tester, accepted: false);
    expect(find.textContaining('verbunden'), findsNothing);
    expect(find.text('Chat öffnen'), findsNothing);

    await tester.tap(find.text('Schließen'));
    await close(tester);
    expect(await result, VerificationSuccessAction.close);
  });

  test('waiting ends once the contact accepts, or at the timeout', () async {
    await insertContact(accepted: false);
    expect(
      await KeyVerificationService.waitUntilConnected(
        7,
        timeout: const Duration(milliseconds: 200),
      ),
      isNull,
    );

    final waiting = KeyVerificationService.waitUntilConnected(
      7,
      timeout: const Duration(seconds: 5),
    );
    await contacts.updateContact(
      id: 7,
      patch: const ContactPatch(accepted: true),
      transaction: currentDatabaseSession(),
    );
    expect((await waiting)?.userId, 7);
  });
}

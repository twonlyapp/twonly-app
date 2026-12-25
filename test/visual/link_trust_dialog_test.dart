import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/visual/components/link_trust_dialog.comp.dart';

void main() {
  Future<Future<bool>> openDialog(WidgetTester tester, String locale) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(locale),
        home: Builder(
          builder: (builderContext) {
            context = builderContext;
            return const Scaffold();
          },
        ),
      ),
    );
    final result = LinkTrustDialog.show(
      context,
      title: 'Verification',
      message: 'Did the link come from the person?',
    );
    await tester.pumpAndSettle();
    expect(find.byType(LinkTrustDialog), findsOneWidget);
    return result;
  }

  testWidgets('confirming closes the dialog and trusts the link', (
    tester,
  ) async {
    final result = await openDialog(tester, 'de');

    await tester.tap(find.text('Ja, der Link kommt direkt von der Person.'));
    await tester.pumpAndSettle();

    expect(find.byType(LinkTrustDialog), findsNothing);
    expect(await result, isTrue);
  });

  testWidgets('cancelling closes the dialog without trusting the link', (
    tester,
  ) async {
    final result = await openDialog(tester, 'en');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(LinkTrustDialog), findsNothing);
    expect(await result, isFalse);
  });

  testWidgets('tapping outside closes the dialog without trusting the link', (
    tester,
  ) async {
    final result = await openDialog(tester, 'en');

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(find.byType(LinkTrustDialog), findsNothing);
    expect(await result, isFalse);
  });
}

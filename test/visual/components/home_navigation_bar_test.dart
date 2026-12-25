import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

import '../../helpers/icon_finder.dart';

void main() {
  testWidgets('home tabs stay icon-only and retain accessible labels', (
    tester,
  ) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    final taps = <int>[];
    const icons = [MyIcons.chats, MyIcons.camera, MyIcons.mediaLibrary];
    const filledIcons = [
      MyIcons.chatsFilled,
      MyIcons.cameraFilled,
      MyIcons.mediaLibraryFilled,
    ];
    const labels = ['Chats', 'Camera', 'Memories'];

    for (var selected = 0; selected < icons.length; selected++) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            bottomNavigationBar: HomeNavigationBar(
              pageController: controller,
              currentIndex: selected,
              onSelect: taps.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Text), findsNothing);
      expect(find.byType(MyIcon), findsNWidgets(3));
      for (var i = 0; i < icons.length; i++) {
        final tab = find.bySemanticsLabel(labels[i]);
        final icon = findMyIcon(i == selected ? filledIcons[i] : icons[i]);
        expect(tab, findsOneWidget);
        expect(tester.getSize(icon), const Size.square(24));
        expect(tester.getCenter(icon), tester.getCenter(tab));
      }
      await tester.tap(findMyIcon(icons[(selected + 1) % icons.length]));
    }
    expect(taps, [1, 2, 0]);
  });
}

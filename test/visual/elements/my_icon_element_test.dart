import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/themes/dark.dart';
import 'package:twonly/src/visual/themes/light.dart';

import '../../helpers/icon_finder.dart';

void main() {
  testWidgets('inherits size, scaling and opacity and tints explicit colors', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: IconTheme(
            data: IconThemeData(
              size: 20,
              color: Colors.teal,
              opacity: 0.5,
              applyTextScaling: true,
            ),
            child: Row(
              children: [
                MyIcon(MyIcons.search),
                MyIcon(
                  MyIcons.favorite,
                  size: 16,
                  color: Color(0x80FF0000),
                  semanticLabel: 'Favorite',
                  applyTextScaling: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final glyphs = tester.widgetList<RichText>(find.byType(RichText)).toList();
    expect(
      glyphs.first.text.style!.color,
      isSameColorAs(Colors.teal.withValues(alpha: 0.5)),
    );
    expect(glyphs.first.text.style!.fontSize, 30);
    expect(
      glyphs.last.text.style!.color,
      isSameColorAs(const Color(0x40FF0000)),
    );
    expect(glyphs.last.text.style!.fontFamily, 'MyIcons');
    expect(tester.getSize(findMyIcon(MyIcons.favorite)), const Size.square(16));
    expect(find.bySemanticsLabel('Favorite'), findsOneWidget);
  });

  testWidgets('only directional icons flip in RTL', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.rtl,
        child: Row(
          children: [MyIcon(MyIcons.arrowBack), MyIcon(MyIcons.search)],
        ),
      ),
    );
    final transform = tester.widget<Transform>(find.byType(Transform));
    expect(transform.transform.entry(0, 0), -1);
    expect(
      find.descendant(
        of: findMyIcon(MyIcons.arrowBack),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
  });

  testWidgets('casts shadows without changing its size', (tester) async {
    const shadows = [Shadow(blurRadius: 4, offset: Offset(1, 2))];
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MyIcon(
            MyIcons.textFieldsRounded,
            size: 32,
            color: Colors.white,
            shadows: shadows,
          ),
        ),
      ),
    );
    final glyph = tester.widget<RichText>(find.byType(RichText));
    expect(glyph.text.style!.shadows, shadows);
    expect(tester.getSize(find.byType(MyIcon)), const Size.square(32));
  });

  for (final theme in [lightTheme, darkTheme]) {
    testWidgets('buttons follow the ${theme.brightness} icon theme', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme.copyWith(platform: TargetPlatform.iOS),
          home: const Scaffold(
            body: Row(
              children: [
                BackButton(),
                CloseButton(),
                IconButton(
                  onPressed: null,
                  disabledColor: Colors.deepOrange,
                  iconSize: 18,
                  icon: MyIcon(MyIcons.add),
                ),
              ],
            ),
          ),
        ),
      );
      expect(findMyIcon(MyIcons.arrowBackIosNewRounded), findsOneWidget);
      expect(findMyIcon(MyIcons.close), findsOneWidget);
      final disabled = tester.widget<RichText>(
        find.descendant(
          of: findMyIcon(MyIcons.add),
          matching: find.byType(RichText),
        ),
      );
      expect(disabled.text.style!.color, isSameColorAs(Colors.deepOrange));
      expect(disabled.text.style!.fontSize, 18);
    });
  }
}

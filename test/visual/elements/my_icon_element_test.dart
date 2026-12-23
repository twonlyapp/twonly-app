import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/svg_icon.element.dart';
import 'package:twonly/src/visual/themes/dark.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import '../../helpers/icon_finder.dart';

void main() {
  testWidgets('every registered icon is bundled and decodes', (tester) async {
    final paths = MyIcons.values.map((icon) => icon.assetPath).toSet();
    expect(paths, hasLength(MyIcons.values.length));
    for (final path in paths) {
      final svg = await rootBundle.loadString(path);
      final info = await vg.loadPicture(SvgStringLoader(svg), null);
      expect(info.size, const Size.square(24), reason: path);
      info.picture.dispose();
    }
  });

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
    await tester.pumpAndSettle();
    final icons = tester.widgetList<SvgIcon>(find.byType(SvgIcon)).toList();
    expect(icons.first.color, Colors.teal.withValues(alpha: 0.5));
    expect(icons.first.size, 30);
    expect(icons.last.color, const Color(0x40FF0000));
    final pictures = tester.widgetList<SvgPicture>(find.byType(SvgPicture));
    expect(
      pictures.last.colorFilter,
      const ColorFilter.mode(Color(0x40FF0000), BlendMode.srcIn),
    );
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

  testWidgets('only the blurred shadow is rasterized, keeping the icon sharp', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Center(
        child: MyIcon(
          MyIcons.textFieldsRounded,
          size: 32,
          color: Colors.white,
          shadows: [Shadow(blurRadius: 4, offset: Offset(1, 2))],
        ),
      ),
    );
    final icons = tester.widgetList<SvgIcon>(find.byType(SvgIcon)).toList();
    expect(icons.first.assetPath, icons.last.assetPath);
    expect(icons.first.color, Colors.black);
    expect(icons.last.color, Colors.white);
    final pictures = tester.widgetList<SvgPicture>(find.byType(SvgPicture));
    expect(pictures.first.renderingStrategy, RenderingStrategy.raster);
    expect(pictures.last.renderingStrategy, RenderingStrategy.picture);
    expect(find.byType(ImageFiltered), findsOneWidget);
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
      final disabled = tester.widget<SvgIcon>(
        find.descendant(
          of: findMyIcon(MyIcons.add),
          matching: find.byType(SvgIcon),
        ),
      );
      expect(disabled.color, Colors.deepOrange);
      expect(disabled.size, 18);
    });
  }
}

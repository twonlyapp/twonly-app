import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

const _regenerate = 'run python3 scripts/generate_icon_font.py';
// Skia draws glyphs this large as plain paths. Smaller ones get the platform's
// text smoothing, which would hide real differences.
const _size = 576;

String _camelCase(String name) => name.replaceAllMapped(
  RegExp('_(.)'),
  (match) => match.group(1)!.toUpperCase(),
);

void main() {
  final sources = {
    for (final file in Directory('assets/icons').listSync().whereType<File>())
      if (file.path.endsWith('.svg') &&
          !file.uri.pathSegments.last.startsWith('verified_badge'))
        _camelCase(file.uri.pathSegments.last.replaceAll('.svg', '')): file
            .readAsStringSync(),
  };

  setUpAll(() async {
    await (FontLoader(
      'MyIcons',
    )..addFont(rootBundle.load('assets/fonts/MyIcons.ttf'))).load();
  });

  test('the enum matches the SVG files', () {
    expect(
      MyIcons.values.map((icon) => icon.name).toSet(),
      sources.keys.toSet(),
      reason: _regenerate,
    );
    expect(
      MyIcons.values.map((icon) => icon.data.codePoint).toSet(),
      hasLength(MyIcons.values.length),
    );
    for (final icon in MyIcons.values) {
      expect(
        icon.data.matchTextDirection,
        sources[icon.name]!.contains('data-mirror-rtl="true"'),
        reason: '${icon.name}: $_regenerate',
      );
    }
  });

  testWidgets('every glyph looks like its SVG', (tester) async {
    final key = GlobalKey();
    final different = <String>[];

    Future<Uint8List> alphaOf(Widget child) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(key: key, child: child),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      expect(boundary.size, Size.square(_size.toDouble()));
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      });
      return Uint8List.fromList([
        for (var i = 3; i < bytes!.length; i += 4) bytes[i],
      ]);
    }

    for (final icon in MyIcons.values) {
      final svg = await tester.runAsync(
        () => vg.loadPicture(SvgStringLoader(sources[icon.name]!), null),
      );
      final expected = await alphaOf(
        CustomPaint(
          size: Size.square(_size.toDouble()),
          painter: _PicturePainter(svg!),
        ),
      );
      final actual = await alphaOf(
        MyIcon(icon, size: _size.toDouble(), color: const Color(0xFF000000)),
      );
      svg.picture.dispose();

      var ink = 0;
      var difference = 0;
      var wrongPixels = 0;
      for (var i = 0; i < expected.length; i++) {
        final delta = (expected[i] - actual[i]).abs();
        ink += expected[i];
        difference += delta;
        // Antialiasing alone changes an edge pixel by less than this.
        if (delta > 128) wrongPixels++;
      }
      expect(ink, greaterThan(0), reason: '${icon.name} has an empty SVG');
      final ratio = difference / ink;
      if (ratio > 0.01 || wrongPixels > 20) {
        different.add(
          '${icon.name}: ${(ratio * 100).toStringAsFixed(1)}% differs, '
          '$wrongPixels wrong pixels',
        );
      }
    }
    expect(different, isEmpty, reason: _regenerate);
  });
}

class _PicturePainter extends CustomPainter {
  const _PicturePainter(this.info);

  final PictureInfo info;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..scale(size.width / info.size.width, size.height / info.size.height)
      ..drawPicture(info.picture);
  }

  @override
  bool shouldRepaint(_PicturePainter oldDelegate) => info != oldDelegate.info;
}

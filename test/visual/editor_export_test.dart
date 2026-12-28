import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/background.layer.dart';

import '../helpers/native_api.dart';

const _canvas = Size(60, 100);
const _pixelRatio = 2.0;

/// A photo with a different colour in every pixel, so a misplaced or
/// rescaled copy shows up as a mismatch.
Future<ui.Image> _photo(int width, int height, {int alpha = 255}) {
  final pixels = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      pixels[i] = x * 2;
      pixels[i + 1] = y * 2;
      pixels[i + 2] = (x * y) % 256;
      pixels[i + 3] = alpha;
    }
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// What the editor's repaint boundary captures: optionally the photo, then a
/// small opaque sticker and a half transparent stroke on top.
Future<ui.Image> _screenshot(
  ui.Image photo,
  BackgroundTransform transform, {
  required bool withPhoto,
}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(_pixelRatio);
  if (withPhoto) paintBackgroundImage(canvas, _canvas, photo, transform);
  canvas
    ..drawRect(
      const Rect.fromLTWH(10, 10, 12, 8),
      Paint()..color = const Color(0xFF0000FF),
    )
    ..drawLine(
      const Offset(5, 60),
      const Offset(55, 80),
      Paint()
        ..color = const Color(0x80FF0000)
        ..strokeWidth = 4,
    );
  final picture = recorder.endRecording();
  return picture.toImage(
    (_canvas.width * _pixelRatio).ceil(),
    (_canvas.height * _pixelRatio).ceil(),
  );
}

Future<Uint8List> _rgba(ui.Image image) async {
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  return data!.buffer.asUint8List();
}

Future<ui.Image> _compose(
  ui.Image capture,
  ui.Image photo,
  BackgroundTransform transform,
) => composeOverBackground(
  capture: capture,
  canvasSize: _canvas,
  pixelRatio: _pixelRatio,
  background: photo,
  transform: transform,
);

void main() {
  const transforms = {
    'untouched': BackgroundTransform.identity,
    'zoomed, moved and rotated': BackgroundTransform(
      offset: Offset(7, -11),
      scale: 1.7,
      rotation: 0.4,
    ),
  };

  for (final MapEntry(key: name, value: transform) in transforms.entries) {
    testWidgets('a complete screenshot is exported unchanged ($name)', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final photo = await _photo(120, 200);
        final capture = await _screenshot(photo, transform, withPhoto: true);
        final composed = await _compose(capture, photo, transform);
        expect(await _rgba(composed), await _rgba(capture));
      });
    });

    testWidgets('a screenshot missing the photo gets it back ($name)', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final photo = await _photo(120, 200);
        final complete = await _screenshot(photo, transform, withPhoto: true);
        final missing = await _screenshot(photo, transform, withPhoto: false);
        final composed = await _rgba(
          await _compose(missing, photo, transform),
        );
        final expected = await _rgba(complete);
        // Blending the half transparent stroke onto the photo in one step or
        // via the screenshot rounds differently by at most a step or two.
        var largest = 0;
        for (var i = 0; i < expected.length; i++) {
          largest = max(largest, (composed[i] - expected[i]).abs());
          if (i % 4 == 3) expect(composed[i], expected[i], reason: 'alpha $i');
        }
        expect(largest, lessThanOrEqualTo(2));
      });
    });
  }

  testWidgets('every exported pixel the photo covers is opaque', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // A wide photo leaves transparent bars above and below it.
      final photo = await _photo(200, 100);
      final missing = await _screenshot(
        photo,
        BackgroundTransform.identity,
        withPhoto: false,
      );
      final pixels = await _rgba(
        await _compose(missing, photo, BackgroundTransform.identity),
      );
      final width = (_canvas.width * _pixelRatio).ceil();
      final height = (_canvas.height * _pixelRatio).ceil();
      // The photo is 120x60 pixels, centred: rows 70 to 129.
      for (var y = 71; y < 129; y++) {
        for (var x = 0; x < width; x++) {
          expect(pixels[(y * width + x) * 4 + 3], 255, reason: 'at $x,$y');
        }
      }
      expect(pixels[3], 0, reason: 'the bars stay transparent');
      expect(pixels[((height - 1) * width) * 4 + 3], 0);
    });
  });

  testWidgets('a transparent camera capture is recognised', (tester) async {
    await tester.runAsync(() async {
      expect(
        await ScreenshotImageHelper(
          image: await _photo(90, 160),
        ).showsPicture(),
        isTrue,
      );
      expect(
        await ScreenshotImageHelper(
          image: await _photo(90, 160, alpha: 0),
        ).showsPicture(),
        isFalse,
      );
      // Soft edges of a face filter may be see-through, but are a picture.
      expect(
        await ScreenshotImageHelper(
          image: await _photo(90, 160, alpha: 128),
        ).showsPicture(),
        isTrue,
      );
      expect(await ScreenshotImageHelper().showsPicture(), isFalse);
    });
  });

  testWidgets('the fast PNG keeps every pixel of the editor image', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await initializeNativeDatabase();
      for (final alpha in [255, 128]) {
        final photo = await _photo(90, 160, alpha: alpha);
        final png = await ScreenshotImageHelper(image: photo).getBytes();
        expect(png!.sublist(1, 4), 'PNG'.codeUnits);
        final decoded = await decodeImageFromList(png);
        expect(await _rgba(decoded), await _rgba(photo), reason: '$alpha');
      }
    });
  });
}

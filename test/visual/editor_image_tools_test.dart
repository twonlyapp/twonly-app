import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_image_tools.dart';

void main() {
  test('maps editor points to rendered image pixels', () {
    expect(
      editorPointToImagePixel(
        point: const Offset(25, 100),
        editorSize: const Size(100, 200),
        imageWidth: 400,
        imageHeight: 800,
      ),
      (x: 100, y: 400),
    );
    expect(
      editorPointToImagePixel(
        point: const Offset(100, 10),
        editorSize: const Size(100, 200),
        imageWidth: 400,
        imageHeight: 800,
      ),
      isNull,
    );
  });

  test('maps fractional selections outward to complete pixels', () {
    final crop = editorRectToImageCrop(
      selection: const Rect.fromLTRB(10.2, 20.2, 49.8, 79.8),
      editorSize: const Size(100, 100),
      imageWidth: 200,
      imageHeight: 300,
    );

    expect((crop.x, crop.y), (20, 60));
    expect((crop.width, crop.height), (80, 180));
  });

  test('reuses one rendered frame for multiple color samples', () {
    final bytes = ByteData(8)
      ..setUint8(0, 10)
      ..setUint8(1, 20)
      ..setUint8(2, 30)
      ..setUint8(3, 255)
      ..setUint8(4, 40)
      ..setUint8(5, 50)
      ..setUint8(6, 60)
      ..setUint8(7, 255);
    final sampler = EditorImageColorSampler(
      bytes: bytes,
      imageWidth: 2,
      imageHeight: 1,
    );

    expect(
      sampler.sample(const Offset(10, 5), const Size(100, 10)),
      const Color.fromARGB(255, 10, 20, 30),
    );
    expect(
      sampler.sample(const Offset(90, 5), const Size(100, 10)),
      const Color.fromARGB(255, 40, 50, 60),
    );
  });

  test('centers a sticker independently of the selected source area', () {
    final offset = centeredStickerLayerOffset(
      editorSize: const Size(300, 500),
      displayedStickerSize: const Size(120, 80),
    );
    final visibleCenter = offset + const Offset(36 + 60, 36 + 40);

    expect(visibleCenter, const Offset(150, 250));
  });

  test('crops the selected region from RGBA pixels', () {
    // A 4x4 image whose red and green channels encode x and y.
    final rgba = Uint8List(4 * 4 * 4);
    for (var y = 0; y < 4; y++) {
      for (var x = 0; x < 4; x++) {
        rgba.setAll((y * 4 + x) * 4, [x * 50, y * 50, 0, 255]);
      }
    }

    final crop = editorRectToImageCrop(
      selection: const Rect.fromLTWH(1, 1, 2, 2),
      editorSize: const Size(4, 4),
      imageWidth: 4,
      imageHeight: 4,
    );
    final cropped = cropRgba(rgba, imageWidth: 4, crop: crop);

    expect((crop.width, crop.height), (2, 2));
    expect(cropped, [
      50, 50, 0, 255, 100, 50, 0, 255, //
      50, 100, 0, 255, 100, 100, 0, 255,
    ]);
  });
}

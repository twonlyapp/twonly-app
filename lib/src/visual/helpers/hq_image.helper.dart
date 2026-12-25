import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/painting.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';

/// Long edge of the copy of the preview screenshot the photo is compared
/// with. Plenty to tell a mirrored or different picture apart, and small
/// enough to cost nothing.
const int _referenceLongEdge = 128;

/// HQ images: turns the camera's own photo into an editor image showing
/// exactly what [preview], the screenshot of the camera preview, shows.
///
/// Completes with null when there is no photo or it does not match the
/// screenshot; the editor keeps the screenshot then.
Future<ScreenshotImageHelper?> prepareHqImage(
  Future<XFile?> still,
  ui.Image preview,
) async {
  final started = Stopwatch()..start();
  // Scaled now, while the screenshot is certainly alive. The photo usually
  // needs a few hundred milliseconds more.
  final reference = await _scaledDown(preview);
  final file = await still;
  if (file == null || reference == null) return null;
  try {
    final prepared = await RustApi.prepareCameraStill(
      path: file.path,
      reference: reference.rgba,
      referenceWidth: reference.width,
      referenceHeight: reference.height,
    );
    if (prepared == null) return null;
    final image = await _imageFromRgba(
      prepared.rgba,
      prepared.width,
      prepared.height,
    );
    Log.info(
      'HQ image ${prepared.width}x${prepared.height} ready '
      '${started.elapsedMilliseconds} ms after the shutter',
    );
    return ScreenshotImageHelper(
      image: image,
      rgbaPixels: ByteData.sublistView(prepared.rgba),
    );
  } on Object catch (error, stackTrace) {
    Log.warn('Could not prepare HQ image', error, stackTrace);
    return null;
  } finally {
    unawaited(
      File(file.path).delete().then<void>(
        (_) {},
        onError: (Object error) =>
            Log.warn('Could not delete HQ still: $error'),
      ),
    );
  }
}

typedef _Reference = ({Uint8List rgba, int width, int height});

Future<_Reference?> _scaledDown(ui.Image image) async {
  final landscape = image.width >= image.height;
  final longEdge = landscape ? image.width : image.height;
  final shortEdge = landscape ? image.height : image.width;
  final scaledShort = (_referenceLongEdge * shortEdge / longEdge).round().clamp(
    2,
    _referenceLongEdge,
  );
  final width = landscape ? _referenceLongEdge : scaledShort;
  final height = landscape ? scaledShort : _referenceLongEdge;

  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  try {
    final small = await picture.toImage(width, height);
    try {
      final pixels = await small.toByteData();
      if (pixels == null) return null;
      return (
        rgba: pixels.buffer.asUint8List(
          pixels.offsetInBytes,
          pixels.lengthInBytes,
        ),
        width: width,
        height: height,
      );
    } finally {
      small.dispose();
    }
  } on Object catch (error, stackTrace) {
    Log.warn('Could not scale the preview screenshot', error, stackTrace);
    return null;
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _imageFromRgba(Uint8List rgba, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

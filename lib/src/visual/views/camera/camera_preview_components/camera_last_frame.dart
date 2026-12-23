import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';

/// A tiny picture of what the camera showed last. It stands in for the
/// preview, blurred, while the camera starts again, and the live picture
/// fades in over it.
///
/// It is only [_width] pixels wide, too few to make anything out, and only
/// kept in memory: a cold start of the app begins without it.
abstract final class CameraLastFrame {
  static const _width = 36.0;

  /// The PNG of the last frame, once one was taken.
  static final ValueNotifier<Uint8List?> image = ValueNotifier(null);

  static bool _remembering = false;

  /// Takes the frame [screenshot] shows now. Best effort: a preview that is
  /// not painted, or whose texture is already gone, keeps the previous one.
  ///
  /// The capture is taken synchronously from the current layer tree, so a
  /// caller may close the preview right after calling this.
  static Future<void> remember(ScreenshotController screenshot) async {
    final size = screenshot.size;
    if (_remembering || size == null || size.width <= 0) return;
    _remembering = true;
    try {
      final capture = await screenshot.capture(
        pixelRatio: _width / size.width,
        retries: 0,
      );
      final picture = capture?.image;
      if (capture == null || picture == null) return;
      try {
        if (!await capture.showsOpaquePicture()) return;
        final png = await picture.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) return;
        final bytes = png.buffer.asUint8List(
          png.offsetInBytes,
          png.lengthInBytes,
        );
        image.value = bytes;
      } finally {
        picture.dispose();
      }
    } on Object catch (error, stackTrace) {
      Log.warn('Could not keep the last camera frame', error, stackTrace);
    } finally {
      _remembering = false;
    }
  }
}

/// [CameraLastFrame], blurred and covering its box. Empty without a frame.
class CameraLastFrameView extends StatelessWidget {
  const CameraLastFrameView({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Uint8List?>(
      valueListenable: CameraLastFrame.image,
      builder: (context, bytes, _) {
        if (bytes == null) return const SizedBox.expand();
        return ClipRect(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 18,
              sigmaY: 18,
              tileMode: TileMode.mirror,
            ),
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              gaplessPlayback: true,
            ),
          ),
        );
      },
    );
  }
}

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as io;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/src/utils/log.dart';

class ScreenshotImageHelper {
  /// [rgbaPixels] are [image]'s straight RGBA pixels when the caller already
  /// has them, which saves reading a large image back from the GPU.
  ScreenshotImageHelper({
    this.image,
    this.imageBytes,
    this.imageBytesFuture,
    this.file,
    ByteData? rgbaPixels,
  }) : _pixels = rgbaPixels == null ? null : Future.value(rgbaPixels);

  io.Image? image;
  Uint8List? imageBytes;
  Future<Uint8List>? imageBytesFuture;
  File? file;

  /// Encoding [image] takes long enough to be noticeable, so callers asking at
  /// the same time share one encode.
  Future<Uint8List?>? _pendingBytes;
  Future<ByteData?>? _pixels;

  /// The straight (not premultiplied) RGBA pixels of [image]. Reading them
  /// back is cheap compared to encoding, and they are kept until [getBytes]
  /// encoded them, so checking a capture does not read it twice.
  Future<ByteData?> pixels() {
    final image = this.image;
    if (image == null) return Future.value();
    return _pixels ??= image.toByteData(
      format: io.ImageByteFormat.rawStraightRgba,
    );
  }

  /// Whether [image] really holds a picture: a camera capture fills its whole
  /// area, one taken before the preview was painted is fully transparent.
  /// Pixels that are only partly see-through count as picture. Checks a grid of
  /// pixels, not every one.
  Future<bool> showsPicture() async {
    final image = this.image;
    final pixels = await this.pixels();
    if (image == null || pixels == null) return false;
    const grid = 32;
    var painted = 0;
    for (var row = 0; row < grid; row++) {
      final y = ((row + 0.5) * image.height / grid).floor();
      for (var column = 0; column < grid; column++) {
        final x = ((column + 0.5) * image.width / grid).floor();
        if (pixels.getUint8((y * image.width + x) * 4 + 3) != 0) painted++;
      }
    }
    // A real capture is painted everywhere; allow a few odd pixels.
    return painted >= grid * grid * 0.95;
  }

  Future<Uint8List?> getBytes() {
    if (imageBytes != null) return Future.value(imageBytes);
    return _pendingBytes ??= _loadBytes().whenComplete(
      () => _pendingBytes = null,
    );
  }

  Future<Uint8List?> _loadBytes() async {
    if (imageBytes != null) {
      return imageBytes;
    }
    if (imageBytesFuture != null) {
      try {
        return imageBytes = await imageBytesFuture;
      } catch (e, stackTrace) {
        Log.warn('Could not resolve editor image bytes', e, stackTrace);
        return null;
      }
    }
    if (file != null) {
      try {
        return imageBytes = await file!.readAsBytes();
      } catch (e, stackTrace) {
        Log.warn('Could not read editor image file', e, stackTrace);
        return null;
      }
    }
    final image = this.image;
    if (image == null) return null;
    final started = Stopwatch()..start();
    try {
      final pixels = await this.pixels();
      final readbackMs = started.elapsedMilliseconds;
      if (pixels != null) {
        final png = await RustApi.encodeRgbaPng(
          rgba: pixels.buffer.asUint8List(
            pixels.offsetInBytes,
            pixels.lengthInBytes,
          ),
          width: image.width,
          height: image.height,
        );
        Log.info(
          'Encoded ${image.width}x${image.height} editor image in '
          '${started.elapsedMilliseconds} ms ($readbackMs ms reading pixels)',
        );
        _pixels = null;
        return imageBytes = png;
      }
    } catch (e, stackTrace) {
      Log.warn('Fast PNG encode failed, using Flutter', e, stackTrace);
    }
    final img = await image.toByteData(format: io.ImageByteFormat.png);
    if (img == null) {
      Log.warn('Got no image');
      return null;
    }
    _pixels = null;
    return imageBytes = img.buffer.asUint8List();
  }
}

class ScreenshotController {
  ScreenshotController() {
    _containerKey = GlobalKey();
  }
  late GlobalKey _containerKey;

  /// The logical size of the captured area, null while it is not laid out.
  Size? get size {
    final box = _containerKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : null;
  }

  /// Where [key]'s widget sits in the captured area, in fractions of its
  /// width and height, or null while either is not laid out.
  Rect? relativeRect(GlobalKey key) {
    final container = _containerKey.currentContext?.findRenderObject();
    final target = key.currentContext?.findRenderObject();
    if (container is! RenderBox ||
        target is! RenderBox ||
        !container.hasSize ||
        !target.hasSize ||
        container.size.isEmpty) {
      return null;
    }
    final size = container.size;
    final topLeft = target.localToGlobal(Offset.zero, ancestor: container);
    return Rect.fromLTWH(
      topLeft.dx / size.width,
      topLeft.dy / size.height,
      target.size.width / size.width,
      target.size.height / size.height,
    );
  }

  Future<ScreenshotImageHelper?> capture({
    double? pixelRatio,
    int retries = 20,
  }) async {
    try {
      final findRenderObject = _containerKey.currentContext?.findRenderObject();
      if (findRenderObject == null) {
        return null;
      }
      final boundary = findRenderObject as RenderRepaintBoundary;

      final context = _containerKey.currentContext;
      var tmpPixelRatio = pixelRatio;
      if (tmpPixelRatio == null) {
        if (context != null && context.mounted) {
          tmpPixelRatio =
              tmpPixelRatio ?? MediaQuery.of(context).devicePixelRatio;
        }
      }
      final image = await boundary.toImage(pixelRatio: tmpPixelRatio ?? 1);
      return ScreenshotImageHelper(image: image);
    } catch (e) {
      if (retries > 0) {
        final completer = Completer<ScreenshotImageHelper?>();
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final result = await capture(
            pixelRatio: pixelRatio,
            retries: retries - 1,
          );
          completer.complete(result);
        });
        Timer(const Duration(milliseconds: 50), () {
          if (!completer.isCompleted) {
            WidgetsBinding.instance.scheduleFrame();
          }
        });
        return completer.future;
      }
      Log.warn('Could not capture screenshot: $e');
    }
    return null;
  }
}

class Screenshot extends StatefulWidget {
  const Screenshot({
    required this.child,
    required this.controller,
    super.key,
  });
  final Widget? child;
  final ScreenshotController controller;

  @override
  State<Screenshot> createState() {
    return ScreenshotState();
  }
}

class ScreenshotState extends State<Screenshot> with TickerProviderStateMixin {
  late ScreenshotController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller;
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: _controller._containerKey,
      child: widget.child,
    );
  }
}

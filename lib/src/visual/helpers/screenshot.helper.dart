import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as io;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:twonly/src/utils/log.dart';

class ScreenshotImageHelper {
  ScreenshotImageHelper({
    this.image,
    this.imageBytes,
    this.imageBytesFuture,
    this.file,
  });

  io.Image? image;
  Uint8List? imageBytes;
  Future<Uint8List>? imageBytesFuture;
  File? file;

  Future<Uint8List?> getBytes() async {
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
    if (image == null) return null;
    final img = await image!.toByteData(format: io.ImageByteFormat.png);
    if (img == null) {
      Log.warn('Got no image');
      return null;
    }
    return imageBytes = img.buffer.asUint8List();
  }
}

class ScreenshotController {
  ScreenshotController() {
    _containerKey = GlobalKey();
  }
  late GlobalKey _containerKey;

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

import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

/// The image flying between a memory's thumbnail and the full screen viewer.
///
/// Starts with the thumbnail and switches to the screen-size image of [file]
/// as soon as that is decoded, usually during the flight, so the memory
/// arrives sharp instead of turning sharp only once the flight ended. An
/// image decoded before already flies sharp from the start.
class MemoryHeroShuttle extends StatefulWidget {
  const MemoryHeroShuttle({
    required this.thumbnail,
    required this.file,
    required this.animation,
    required this.thumbnailFit,
    required this.viewerFit,
    super.key,
  });

  final ImageInfo thumbnail;

  /// What the viewer shows; null for media it does not show as an image.
  final File? file;
  final Animation<double> animation;
  final BoxFit thumbnailFit;
  final BoxFit viewerFit;

  @override
  State<MemoryHeroShuttle> createState() => _MemoryHeroShuttleState();
}

class _MemoryHeroShuttleState extends State<MemoryHeroShuttle> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _full;

  @override
  void initState() {
    super.initState();
    final file = widget.file;
    if (file == null) return;
    final stream = viewerImageProvider(file).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, synchronousCall) {
        if (_full != null) {
          info.dispose();
          return;
        }
        if (synchronousCall) {
          _full = info;
        } else if (mounted) {
          setState(() => _full = info);
        } else {
          info.dispose();
        }
      },
      // The thumbnail stays; the viewer reports the error itself.
      onError: (_, _) {},
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  void dispose() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _full?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TransitionImage(
      imageInfo: _full ?? widget.thumbnail,
      animation: widget.animation,
      thumbnailFit: widget.thumbnailFit,
      viewerFit: widget.viewerFit,
    );
  }
}

class TransitionImage extends StatelessWidget {
  const TransitionImage({
    required this.imageInfo,
    required this.animation,
    required this.thumbnailFit,
    required this.viewerFit,
    this.background,
    super.key,
  });

  final ImageInfo imageInfo;
  final Animation<double> animation;
  final BoxFit thumbnailFit;
  final BoxFit viewerFit;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) => CustomPaint(
        painter: _TransitionImagePainter(
          image: imageInfo.image,
          scale: imageInfo.scale,
          t: animation.value,
          thumbnailFit: thumbnailFit,
          viewerFit: viewerFit,
          background: background,
        ),
      ),
    );
  }
}

class _TransitionImagePainter extends CustomPainter {
  const _TransitionImagePainter({
    required this.image,
    required this.scale,
    required this.t,
    required this.thumbnailFit,
    required this.viewerFit,
    required this.background,
  });

  final ui.Image? image;
  final double scale;
  final double t;
  final Color? background;
  final BoxFit thumbnailFit;
  final BoxFit viewerFit;

  static final _paint = Paint()
    ..isAntiAlias = true
    ..filterQuality = FilterQuality.medium;
  static const Alignment _alignment = Alignment.center;

  @override
  void paint(Canvas canvas, Size size) {
    final targetImage = image;
    if (targetImage == null || size.isEmpty) return;

    final outputSize = size;
    final inputSize = Size(
      targetImage.width.toDouble(),
      targetImage.height.toDouble(),
    );

    // Calculate source/destination dimensions for both start and end layout states
    final thumbnailSizes = applyBoxFit(thumbnailFit, inputSize / scale, size);
    final viewerSizes = applyBoxFit(viewerFit, inputSize / scale, size);

    // Linearly interpolate intermediate source framing and canvas bounds simultaneously
    final sourceSize =
        Size.lerp(thumbnailSizes.source, viewerSizes.source, t)! * scale;
    final destinationSize = Size.lerp(
      thumbnailSizes.destination,
      viewerSizes.destination,
      t,
    )!;

    final halfWidthDelta = (outputSize.width - destinationSize.width) / 2.0;
    final halfHeightDelta = (outputSize.height - destinationSize.height) / 2.0;
    final dx = halfWidthDelta + _alignment.x * halfWidthDelta;
    final dy = halfHeightDelta + _alignment.y * halfHeightDelta;
    final destinationRect = Offset(dx, dy) & destinationSize;

    final sourceRect = _alignment.inscribe(sourceSize, Offset.zero & inputSize);

    if (background != null) {
      canvas.drawRect(destinationRect.deflate(1), Paint()..color = background!);
    }
    canvas.drawImageRect(targetImage, sourceRect, destinationRect, _paint);
  }

  @override
  bool shouldRepaint(covariant _TransitionImagePainter oldDelegate) {
    return oldDelegate.t != t ||
        oldDelegate.image != image ||
        oldDelegate.scale != scale;
  }
}

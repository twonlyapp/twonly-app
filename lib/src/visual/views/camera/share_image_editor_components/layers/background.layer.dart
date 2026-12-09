import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';

/// The photo itself, painted contained and centered, then zoomed, moved and
/// rotated as the user did with [BackgroundTransformGestures].
class BackgroundLayer extends StatefulWidget {
  const BackgroundLayer({
    required this.layerData,
    super.key,
  });
  final BackgroundLayerData layerData;

  @override
  State<BackgroundLayer> createState() => _BackgroundLayerState();
}

class _BackgroundLayerState extends State<BackgroundLayer> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.layerData.imageLoaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scImage = widget.layerData.image.image;
    if (scImage == null || scImage.image == null) return Container();
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            child: ValueListenableBuilder<BackgroundTransform>(
              valueListenable: widget.layerData.transform,
              builder: (context, transform, child) => Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..translateByDouble(
                    transform.offset.dx,
                    transform.offset.dy,
                    0,
                    1,
                  )
                  ..rotateZ(transform.rotation)
                  ..scaleByDouble(transform.scale, transform.scale, 1, 1),
                child: child,
              ),
              child: CustomPaint(painter: UiImagePainter(scImage.image!)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lets the user zoom, move and rotate the background image with two fingers
/// anywhere on [child] without opening a separate mode. Does nothing while
/// [layerData] is null (videos, or the photo is still loading); the child is
/// kept in the tree either way so its state survives the photo arriving.
///
/// One finger is left alone, so swiping through the filters and tapping to add
/// text keep working. Touches that start on a layer above (text, emoji,
/// sticker) never reach this widget, so those layers keep their own gestures.
class BackgroundTransformGestures extends StatefulWidget {
  const BackgroundTransformGestures({
    required this.layerData,
    required this.child,
    super.key,
  });

  final BackgroundLayerData? layerData;
  final Widget child;

  @override
  State<BackgroundTransformGestures> createState() =>
      _BackgroundTransformGesturesState();
}

class _BackgroundTransformGesturesState
    extends State<BackgroundTransformGestures> {
  static const double _maxScale = 10;

  /// Rotations this close to a quarter turn snap onto it, otherwise the image
  /// can hardly be put back straight.
  static const double _rotationSnap = 5 * math.pi / 180;

  BackgroundTransform _start = BackgroundTransform.identity;

  /// The focal point at the start, relative to the center of the image.
  Offset _startFocal = Offset.zero;
  bool _active = false;

  // The recognizer only exists while there is layer data.
  ValueNotifier<BackgroundTransform> get _transform =>
      widget.layerData!.transform;

  Offset _fromCenter(Offset localPoint) {
    final size = context.size ?? Size.zero;
    return localPoint - size.center(Offset.zero);
  }

  void _begin(ScaleUpdateDetails details) {
    _active = true;
    _start = _transform.value;
    _startFocal = _fromCenter(details.localFocalPoint);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount < 2) {
      // Restart once a second finger joins, so lifting one finger and putting
      // it back down does not make the image jump.
      _active = false;
      return;
    }
    if (!_active) {
      _begin(details);
      return;
    }

    final scale = (_start.scale * details.scale).clamp(1.0, _maxScale);
    final scaleFactor = scale / _start.scale;
    final rotation = _start.rotation + details.rotation;

    // Keep the image point that was under the fingers under the fingers.
    final focal = _fromCenter(details.localFocalPoint);
    final fromStart = (_startFocal - _start.offset) * scaleFactor;
    final cosR = math.cos(details.rotation);
    final sinR = math.sin(details.rotation);
    final rotated = Offset(
      fromStart.dx * cosR - fromStart.dy * sinR,
      fromStart.dx * sinR + fromStart.dy * cosR,
    );

    _transform.value = _clamp(
      BackgroundTransform(
        offset: focal - rotated,
        scale: scale,
        rotation: rotation,
      ),
    );
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (!_active) return;
    _active = false;
    final current = _transform.value;
    final quarter = (current.rotation / (math.pi / 2)).round() * math.pi / 2;
    if ((current.rotation - quarter).abs() < _rotationSnap) {
      _transform.value = _clamp(
        BackgroundTransform(
          offset: current.offset,
          scale: current.scale,
          rotation: quarter == 0 ? 0 : quarter,
        ),
      );
    }
  }

  /// Keeps the image from being dragged away: while it is larger than the
  /// view its edges stay outside of the view, otherwise it stays centered.
  BackgroundTransform _clamp(BackgroundTransform transform) {
    final viewport = context.size;
    final image = widget.layerData!.image;
    if (viewport == null || viewport.isEmpty) return transform;

    final contained = applyBoxFit(
      BoxFit.contain,
      Size(image.width.toDouble(), image.height.toDouble()),
      viewport,
    ).destination;
    final width = contained.width * transform.scale;
    final height = contained.height * transform.scale;
    final cosR = math.cos(transform.rotation).abs();
    final sinR = math.sin(transform.rotation).abs();
    final boundsWidth = width * cosR + height * sinR;
    final boundsHeight = width * sinR + height * cosR;

    final maxX = math.max(0, (boundsWidth - viewport.width) / 2).toDouble();
    final maxY = math.max(0, (boundsHeight - viewport.height) / 2).toDouble();
    return BackgroundTransform(
      offset: Offset(
        transform.offset.dx.clamp(-maxX, maxX),
        transform.offset.dy.clamp(-maxY, maxY),
      ),
      scale: transform.scale,
      rotation: transform.rotation,
    );
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: widget.layerData == null
          ? const {}
          : {
              _TwoFingerScaleGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _TwoFingerScaleGestureRecognizer
                  >(
                    () => _TwoFingerScaleGestureRecognizer(debugOwner: this),
                    (recognizer) => recognizer
                      ..onUpdate = _onScaleUpdate
                      ..onEnd = _onScaleEnd,
                  ),
            },
      child: widget.child,
    );
  }
}

/// A scale recognizer that claims the gesture as soon as a second finger
/// touches down, before a horizontal drag (the filter carousel) can win the
/// arena with fingers that happen to move sideways while pinching.
class _TwoFingerScaleGestureRecognizer extends ScaleGestureRecognizer {
  _TwoFingerScaleGestureRecognizer({super.debugOwner});

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerDownEvent && pointerCount >= 2) {
      resolve(GestureDisposition.accepted);
    }
  }
}

class UiImagePainter extends CustomPainter {
  UiImagePainter(this.image);
  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());

    final sizes = applyBoxFit(BoxFit.contain, imageSize, size);

    final destRect = Alignment.center.inscribe(
      sizes.destination,
      Rect.fromLTWH(0, 0, size.width, size.height),
    );

    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, imageSize.width, imageSize.height),
      destRect,
      Paint(),
    );
  }

  @override
  bool shouldRepaint(covariant UiImagePainter oldDelegate) {
    return image != oldDelegate.image;
  }
}

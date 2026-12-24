import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

/// A full screen image, decoded at screen size, that zooms with two fingers.
///
/// The second finger always starts a pinch, even when a swipe of the viewer
/// around it already took the first one: fingers rarely land together, and
/// the first has often moved a little by then.
///
/// Without [onTap] it reacts to no taps, so a tap reaches the viewer around
/// it at once. With [onTap], a double tap zooms in at the tapped point or
/// back out, and [onTap] gets only the single taps: these are held back until
/// the double tap timeout ran out, so a double tap never counts as one too.
///
/// Until that decode is ready, [placeholder] fills the screen, for example
/// the thumbnail the opening transition flew in with, so there is never an
/// empty frame. Once the user zooms in, the image is replaced by a sharper
/// decode, and the screen-size one stays visible until that is ready.
class ViewerPhotoComp extends StatefulWidget {
  const ViewerPhotoComp({
    required this.file,
    required this.errorBuilder,
    this.placeholder,
    this.onZoomChanged,
    this.onTap,
    this.maxScale = 5,
    super.key,
  });

  final File file;
  final Widget? placeholder;
  final WidgetBuilder errorBuilder;

  /// Called with true once the photo needs all drags for itself: from the
  /// moment a second finger touches it, and for as long as it is zoomed in.
  /// The viewer around it must turn off its own swipes meanwhile.
  final ValueChanged<bool>? onZoomChanged;

  /// Turns on double tap to zoom and is called for single taps.
  final VoidCallback? onTap;

  /// How far the user can zoom in, relative to the image fitting the screen.
  final double maxScale;

  @override
  State<ViewerPhotoComp> createState() => _ViewerPhotoCompState();
}

class _ViewerPhotoCompState extends State<ViewerPhotoComp>
    with SingleTickerProviderStateMixin {
  /// How far a double tap zooms in.
  static const double _doubleTapScale = 2.5;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _imageSize;
  bool _failed = false;
  bool _showDetail = false;
  bool _zoomed = false;
  bool _pinching = false;
  bool _touched = false;

  /// What [ViewerPhotoComp.onZoomChanged] was last told.
  bool _reportedZoom = false;

  /// Where the fingers were at the last pinch update. Null right after a
  /// finger came or went, so that the image does not jump.
  ({Offset focalPoint, double span})? _lastPinch;

  /// Changes with every pinch. A new [InteractiveViewer] drops the pan or
  /// fling of the old one, which would otherwise fight with the pinch.
  int _panGeneration = 0;
  final GlobalKey _imageKey = GlobalKey();
  final _transformation = TransformationController();
  late final AnimationController _zoomAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(_onZoomAnimationTick);
  Animation<Matrix4>? _zoomTween;
  Offset _doubleTapPosition = Offset.zero;

  @override
  void initState() {
    super.initState();
    _transformation.addListener(_onTransformationChanged);
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ViewerPhotoComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) {
      _dropDetail(oldWidget.file);
      _stopListening();
      _imageSize = null;
      _failed = false;
      _showDetail = false;
      // The listener stays quiet: the parent resets its own state with a new
      // file and must not be told during this build.
      _zoomed = false;
      _pinching = false;
      _reportedZoom = false;
      _lastPinch = null;
      _zoomAnimation.stop();
      _transformation.value = Matrix4.identity();
      _resolve();
    }
  }

  @override
  void dispose() {
    _zoomAnimation.dispose();
    _transformation.dispose();
    _stopListening();
    _dropDetail(widget.file);
    super.dispose();
  }

  /// The zoomed decode is several times larger than the screen-size one and
  /// would push the precached neighbours out of the image cache.
  void _dropDetail(File file) {
    if (_showDetail) unawaited(viewerDetailImageProvider(file).evict());
  }

  /// Listens until the widget goes away, which also keeps the decoded image
  /// alive in the cache while it is on screen.
  void _resolve() {
    final stream = viewerImageProvider(
      widget.file,
    ).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, synchronousCall) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (size == _imageSize) return;
        // A cached image arrives while the widget is still being set up.
        if (synchronousCall) {
          _imageSize = size;
        } else if (mounted) {
          setState(() => _imageSize = size);
        }
      },
      onError: (error, stackTrace) {
        Log.warn('Could not show image', error, stackTrace);
        if (mounted) setState(() => _failed = true);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _stopListening() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _onTransformationChanged() {
    // Settling back after a pinch can leave the scale a hair above 1.
    final zoomed = _transformation.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    setState(() {
      _zoomed = zoomed;
      if (zoomed) _showDetail = true;
    });
    _reportZoom();
  }

  void _reportZoom() {
    final zoomed = _zoomed || _pinching;
    if (zoomed == _reportedZoom) return;
    _reportedZoom = zoomed;
    widget.onZoomChanged?.call(zoomed);
  }

  void _onPinchStart() {
    _zoomAnimation.stop();
    setState(() {
      _pinching = true;
      _panGeneration++;
    });
    _reportZoom();
  }

  /// Zooms and moves the image with the fingers. After a pinch, the last
  /// finger left on the screen still moves it.
  void _onPinchUpdate(Iterable<Offset> globalPositions) {
    if (!_pinching) return;
    final box = context.findRenderObject()! as RenderBox;
    // Converted anew each time: the viewer around the image may still be
    // springing back from a swipe.
    final positions = globalPositions.map(box.globalToLocal).toList();
    final focalPoint =
        positions.reduce((a, b) => a + b) / positions.length.toDouble();
    final span =
        positions.fold<double>(0, (sum, p) => sum + (p - focalPoint).distance) /
        positions.length;
    final last = _lastPinch;
    _lastPinch = (focalPoint: focalPoint, span: span);
    if (last == null) return;

    final matrix = _transformation.value;
    final oldScale = matrix.getMaxScaleOnAxis();
    final factor = last.span > 0 && span > 0 ? span / last.span : 1.0;
    final scale = (oldScale * factor).clamp(1.0, widget.maxScale);
    final translation = matrix.getTranslation();
    // Keeps the point between the fingers there, but no edge of the image
    // area comes inside the screen.
    final moved =
        focalPoint -
        (last.focalPoint - Offset(translation.x, translation.y)) *
            (scale / oldScale);
    _transformation.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        moved.dx.clamp(min(0, box.size.width * (1 - scale)), 0),
        moved.dy.clamp(min(0, box.size.height * (1 - scale)), 0),
        0,
      );
  }

  void _onPinchEnd() {
    if (!_pinching) return;
    _lastPinch = null;
    setState(() => _pinching = false);
    if (!_zoomed) _transformation.value = Matrix4.identity();
    _reportZoom();
  }

  void _onZoomAnimationTick() {
    final tween = _zoomTween;
    if (tween != null) _transformation.value = tween.value;
  }

  void _onDoubleTap() {
    final Matrix4 target;
    if (_zoomed) {
      target = Matrix4.identity();
    } else {
      // Keeps the tapped point under the finger.
      final position = _doubleTapPosition;
      target = Matrix4.diagonal3Values(_doubleTapScale, _doubleTapScale, 1)
        ..setTranslationRaw(
          -position.dx * (_doubleTapScale - 1),
          -position.dy * (_doubleTapScale - 1),
          0,
        );
    }
    _zoomTween = Matrix4Tween(begin: _transformation.value, end: target)
        .animate(
          CurvedAnimation(parent: _zoomAnimation, curve: Curves.easeOutCubic),
        );
    _zoomAnimation.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.errorBuilder(context);
    final imageSize = _imageSize;
    if (imageSize == null) {
      return SizedBox.expand(child: widget.placeholder);
    }
    final viewer = InteractiveViewer(
      key: ValueKey(_panGeneration),
      transformationController: _transformation,
      maxScale: widget.maxScale,
      // Unzoomed, one finger drags belong to the viewer around it, such as
      // swiping to the next memory. Zoomed in, they move the image.
      panEnabled: _zoomed,
      // Fingers are left to the pinch below. This is for trackpad and mouse.
      scaleEnabled: !_touched,
      // Moving the image takes over from a running double tap zoom.
      onInteractionStart: (_) => _zoomAnimation.stop(),
      child: SizedBox.expand(
        child: Image(
          key: _imageKey,
          image: _showDetail
              ? viewerDetailImageProvider(widget.file)
              : viewerImageProvider(widget.file),
          fit: BoxFit.contain,
          // Keeps the screen-size image up while the sharper one decodes.
          gaplessPlayback: true,
          errorBuilder: (context, _, _) => widget.errorBuilder(context),
        ),
      ),
    );
    final pinchable = RawGestureDetector(
      gestures: {
        _PinchRecognizer:
            GestureRecognizerFactoryWithHandlers<_PinchRecognizer>(
              () => _PinchRecognizer(debugOwner: this),
              (recognizer) => recognizer
                ..onTouchChanged = ((touched) {
                  setState(() => _touched = touched);
                })
                ..onStart = _onPinchStart
                ..onUpdate = _onPinchUpdate
                ..onFingersChanged = (() => _lastPinch = null)
                ..onEnd = _onPinchEnd,
            ),
      },
      child: viewer,
    );
    final onTap = widget.onTap;
    if (onTap == null) return pinchable;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
      onDoubleTap: _onDoubleTap,
      child: pinchable,
    );
  }
}

/// Reports a pinch from the second finger on until all fingers are gone.
///
/// Unlike [ScaleGestureRecognizer] it keeps following a finger that another
/// recognizer has won, so a swipe that started first cannot prevent a pinch.
/// It never claims a single finger.
///
/// While a page view is being swiped, it hides its content from new touches.
/// So after the first finger, this looks for the next ones on the whole
/// screen instead of waiting for them to reach the image.
class _PinchRecognizer extends OneSequenceGestureRecognizer {
  _PinchRecognizer({super.debugOwner});

  /// Whether any finger is on the screen.
  ValueChanged<bool>? onTouchChanged;
  VoidCallback? onStart;

  /// Gets the global positions of all fingers.
  ValueChanged<Iterable<Offset>>? onUpdate;
  VoidCallback? onFingersChanged;
  VoidCallback? onEnd;

  final _fingers = <int, Offset>{};
  bool _pinching = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (_fingers.isEmpty) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onAnyPointer);
      invokeCallback<void>('onTouchChanged', () => onTouchChanged?.call(true));
    }
    _fingers[event.pointer] = event.position;
    if (_fingers.length < 2) return;
    // Also keeps the fingers from counting as a tap.
    resolve(GestureDisposition.accepted);
    if (!_pinching) {
      _pinching = true;
      invokeCallback<void>('onStart', () => onStart?.call());
    }
    _restart();
  }

  void _onAnyPointer(PointerEvent event) {
    if (event is PointerDownEvent && !_fingers.containsKey(event.pointer)) {
      addPointer(event);
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _fingers[event.pointer] = event.position;
      if (_pinching) _update();
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _fingers.remove(event.pointer);
      if (_pinching && _fingers.isNotEmpty) _restart();
    }
    stopTrackingIfPointerNoLongerDown(event);
  }

  void _restart() {
    invokeCallback<void>('onFingersChanged', () => onFingersChanged?.call());
    _update();
  }

  void _update() {
    invokeCallback<void>('onUpdate', () => onUpdate?.call(_fingers.values));
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _fingers.clear();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
    invokeCallback<void>('onTouchChanged', () => onTouchChanged?.call(false));
    // Leaves a single finger to the other recognizers, such as a tap.
    if (!_pinching) return resolve(GestureDisposition.rejected);
    _pinching = false;
    invokeCallback<void>('onEnd', () => onEnd?.call());
  }

  @override
  void dispose() {
    if (_fingers.isNotEmpty) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
    }
    super.dispose();
  }

  @override
  String get debugDescription => 'pinch';
}

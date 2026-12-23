import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

/// A full screen image, decoded at screen size, that zooms with two fingers.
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
    widget.onZoomChanged?.call(zoomed);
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
      transformationController: _transformation,
      maxScale: widget.maxScale,
      // Unzoomed, one finger drags belong to the viewer around it, such as
      // swiping to the next memory. Zoomed in, they move the image.
      panEnabled: _zoomed,
      // A pinch takes over from a running double tap zoom.
      onInteractionStart: (_) => _zoomAnimation.stop(),
      child: SizedBox.expand(
        child: Image(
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
    final onTap = widget.onTap;
    if (onTap == null) return viewer;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
      onDoubleTap: _onDoubleTap,
      child: viewer,
    );
  }
}

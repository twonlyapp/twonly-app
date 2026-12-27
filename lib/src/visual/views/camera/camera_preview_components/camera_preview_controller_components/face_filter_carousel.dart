import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/utils/misc.dart';

/// The row around the shutter with the filters in it.
///
/// Swiping to the left pulls the filters in from the right, one after the
/// other into the shutter's ring, and pushes [leading] out to the left. The
/// filter inside the ring is the selected one. Swiping on past the last one
/// takes the filter off again. The swipes come from a
/// [FaceFilterSwipeArea], which is larger than this row.
class FaceFilterCarousel extends StatefulWidget {
  const FaceFilterCarousel({
    required this.controller,
    required this.selected,
    required this.onSelected,
    required this.isVideoRecording,
    required this.leading,
    required this.shutter,
    super.key,
  });

  final FaceFilterCarouselController controller;
  final FaceFilterType selected;
  final ValueChanged<FaceFilterType> onSelected;

  /// The filter cannot be changed during a recording, and [leading] stays.
  final bool isVideoRecording;

  /// Left of the shutter, [sideWidth] wide.
  final Widget leading;
  final Widget shutter;

  static const height = 100.0;
  static const sideWidth = 80.0;

  @override
  State<FaceFilterCarousel> createState() => _FaceFilterCarouselState();
}

/// Hands the swipes of a [FaceFilterSwipeArea] to the row, wherever it is.
class FaceFilterCarouselController {
  _FaceFilterCarouselState? _row;

  /// Takes the filter off and runs the row back to its start.
  void turnOff() => _row?._turnOff();
}

class _FaceFilterCarouselState extends State<FaceFilterCarousel>
    with SingleTickerProviderStateMixin {
  /// From the shutter to the first filter beside it.
  static const _firstStep = 88.0;
  static const _step = 72.0;
  static const _bubble = 56.0;

  /// Fills the shutter's ring up to its border.
  static const _bubbleInRing = 82.0;
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 36,
  );
  static const List<FaceFilterType> _filters = FaceFilterType.values;
  static final double _last = _filters.length - 1;

  /// The place in the row that is under the shutter; 1.5 is halfway between
  /// the first and the second filter.
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.selected.index.toDouble(),
  )..addListener(_onMoved);

  late int _selected = widget.selected.index;

  /// Where the row was when the finger came down.
  double _touchedAt = 0;

  /// The row runs back to its start, past filters that are not to be selected.
  bool _turningOff = false;

  @override
  void initState() {
    super.initState();
    widget.controller._row = this;
  }

  @override
  void didUpdateWidget(FaceFilterCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller._row == this) oldWidget.controller._row = null;
      widget.controller._row = this;
    }
    // A recording that starts mid-swipe keeps the nearest filter.
    if (widget.isVideoRecording && !oldWidget.isVideoRecording) {
      _settleAfterTouch();
    }
    if (widget.selected.index != _selected) {
      _selected = widget.selected.index;
      _settleOn(_selected);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final filter in _filters) {
      final asset = filter.previewAsset;
      if (asset != null) precacheImage(AssetImage(asset), context);
    }
  }

  @override
  void dispose() {
    if (widget.controller._row == this) widget.controller._row = null;
    _position.dispose();
    super.dispose();
  }

  /// Selects a filter as soon as it is inside the ring.
  void _onMoved() {
    if (_turningOff) return;
    final nearest = _position.value.round().clamp(0, _filters.length - 1);
    if (nearest == _selected || (_position.value - nearest).abs() > 0.3) return;
    _selected = nearest;
    HapticFeedback.selectionClick();
    widget.onSelected(_filters[nearest]);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final position = _position.value;
    var moved = -details.delta.dx / _step;
    // Past the ends the row follows the finger less and less.
    final over = max(-position, position - _last);
    if (over > 0 && moved.sign == (position < 0 ? -1 : 1)) {
      moved *= max(0, 0.4 - over);
    }
    _position.value = position + moved;
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = -(details.primaryVelocity ?? 0) / _step;
    // Pulled on past the last filter, which was there already.
    final past = _position.value - _last;
    if (_touchedAt > _last - 0.3 &&
        (past > 0.2 || (past > 0 && velocity > 6))) {
      _turnOff();
      return;
    }
    // Where a flick would come to rest.
    final target = (_position.value + velocity * 0.12).round();
    _settleOn(target.clamp(0, _filters.length - 1), velocity: velocity);
  }

  void _turnOff() {
    if (_selected != 0) {
      _selected = 0;
      HapticFeedback.selectionClick();
      widget.onSelected(FaceFilterType.none);
    }
    _settleOn(0);
    _turningOff = true;
  }

  void _settleOn(int index, {double velocity = 0}) {
    _turningOff = false;
    _position.animateWith(
      SpringSimulation(
        _spring,
        _position.value,
        index.toDouble(),
        velocity,
        snapToEnd: true,
      ),
    );
  }

  /// How far right of the shutter something [steps] places away is.
  double _offset(double steps) => steps.abs() <= 1
      ? steps * _firstStep
      : steps.sign * (_firstStep + (steps.abs() - 1) * _step);

  @override
  Widget build(BuildContext context) {
    final recording = widget.isVideoRecording;
    return SizedBox(
      width: double.infinity,
      height: FaceFilterCarousel.height,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedBuilder(
            animation: _position,
            builder: (context, leading) {
              final moved = recording ? 0.0 : max(0, _position.value);
              return Transform.translate(
                offset: Offset(
                  -(FaceFilterCarousel.height + FaceFilterCarousel.sideWidth) /
                          2 -
                      _offset(moved.toDouble()),
                  0,
                ),
                child: leading,
              );
            },
            child: SizedBox(
              width: FaceFilterCarousel.sideWidth,
              child: widget.leading,
            ),
          ),
          for (final filter in _filters)
            if (filter.previewAsset != null)
              _buildBubble(context, filter, recording: recording),
          widget.shutter,
        ],
      ),
    );
  }

  /// Whether a swipe by [distance], negative to the left, moves the row.
  bool _wantsSwipe(double distance) =>
      !widget.isVideoRecording && (distance < 0 || _position.value > 0.01);

  void _onTouch() {
    if (_position.isAnimating) _position.stop();
    _turningOff = false;
    _touchedAt = _position.value;
  }

  /// A touch stops the row; without a swipe it has to come to rest again.
  void _settleAfterTouch() {
    if (!mounted || _position.isAnimating) return;
    final nearest = _position.value.round().clamp(0, _filters.length - 1);
    if (_position.value != nearest) _settleOn(nearest);
  }

  Widget _buildBubble(
    BuildContext context,
    FaceFilterType filter, {
    required bool recording,
  }) {
    final image = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          width: 2,
          color: context.appColor(AppColor.mediaForeground),
        ),
        image: DecorationImage(
          image: AssetImage(filter.previewAsset!),
          fit: BoxFit.cover,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _position,
      builder: (context, image) {
        final steps = filter.index - _position.value;
        final away = steps.abs().clamp(0.0, 1.0);
        // Only the selected filter stays during a recording.
        if (recording && away > 0.5) return const SizedBox.shrink();
        // The filters wait half visible until the row is moved.
        final started = _position.value.clamp(0.0, 1.0);
        final opacity = away < 1 ? 1.0 : 0.6 + 0.4 * started;
        return Transform.translate(
          offset: Offset(_offset(steps), 0),
          child: Opacity(
            opacity: max(opacity, 0.6 + 0.4 * started),
            child: SizedBox.square(
              dimension: _bubbleInRing + (_bubble - _bubbleInRing) * away,
              child: image,
            ),
          ),
        );
      },
      child: Semantics(
        button: true,
        label: filter.label(context.lang),
        child: GestureDetector(
          onTap: recording ? null : () => _settleOn(filter.index),
          child: image,
        ),
      ),
    );
  }
}

/// Where a swipe to the side changes the filter: all of [child].
///
/// Swiping up and down is left to the zoom, and swiping right without a filter
/// to the home view's pages. Without a row nothing is taken.
class FaceFilterSwipeArea extends StatefulWidget {
  const FaceFilterSwipeArea({
    required this.controller,
    required this.enabled,
    required this.child,
    super.key,
  });

  final FaceFilterCarouselController controller;

  /// Off while two fingers zoom.
  final bool enabled;
  final Widget child;

  @override
  State<FaceFilterSwipeArea> createState() => _FaceFilterSwipeAreaState();
}

class _FaceFilterSwipeAreaState extends State<FaceFilterSwipeArea> {
  _FaceFilterCarouselState? get _row => widget.controller._row;

  @override
  void didUpdateWidget(FaceFilterSwipeArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A swipe under way ends here without a last word from its recognizer.
    if (oldWidget.enabled && !widget.enabled) _row?._settleAfterTouch();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    // Also reports touches to the home view below, which then takes the
    // swipes the row does not want.
    behavior: HitTestBehavior.translucent,
    gestures: {
      if (widget.enabled)
        _RowDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_RowDragRecognizer>(
              () => _RowDragRecognizer(debugOwner: this),
              (recognizer) => recognizer
                // The home view's pages go by the phone's own distance for a
                // swipe. A longer one here would leave every swipe to them.
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                // A flick can be over after one or two events: the way until
                // it counts as a swipe moves the row too.
                ..dragStartBehavior = DragStartBehavior.down
                ..wants = ((distance) => _row?._wantsSwipe(distance) ?? false)
                ..onDown = ((_) => _row?._onTouch())
                ..onUpdate = ((details) => _row?._onDragUpdate(details))
                ..onEnd = ((details) => _row?._onDragEnd(details))
                ..onCancel = (() => _row?._settleAfterTouch()),
            ),
    },
    child: widget.child,
  );
}

/// A horizontal drag that leaves alone the direction the row cannot move in.
class _RowDragRecognizer extends HorizontalDragGestureRecognizer {
  _RowDragRecognizer({super.debugOwner});

  /// Whether the row moves for a swipe by this distance, negative to the left.
  bool Function(double distance)? wants;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      (wants?.call(globalDistanceMoved) ?? false) &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );

  @override
  String get debugDescription => 'face filter row';
}

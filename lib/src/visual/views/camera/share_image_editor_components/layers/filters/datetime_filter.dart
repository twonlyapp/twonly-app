import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/filter.layer.dart';

/// The current time in white seven-segment digits, like a retro digital
/// clock. Like an emoji, it can be dragged, pinched and rotated.
class DateTimeFilter extends StatefulWidget {
  const DateTimeFilter({required this.layerData, super.key});

  final FilterLayerData layerData;

  @override
  State<DateTimeFilter> createState() => _DateTimeFilterState();
}

class _DateTimeFilterState extends State<DateTimeFilter> {
  static const double _minScale = 0.4;
  static const double _maxScale = 4;

  Timer? _tick;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  double _startScale = 1;
  double _startRotation = 0;

  FilterLayerData get _data => widget.layerData;

  @override
  void initState() {
    super.initState();
    _scheduleTick();
  }

  /// Rebuild right when the minute changes.
  void _scheduleTick() {
    final now = clock.now();
    final nextMinute = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    _tick = Timer(nextMinute.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startOffset = _data.clockOffset;
    _startFocal = details.focalPoint;
    _startScale = _data.clockScale;
    _startRotation = _data.clockRotation;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    setState(() {
      _data
        ..clockOffset = _startOffset + (details.focalPoint - _startFocal)
        ..clockScale = (_startScale * details.scale).clamp(
          _minScale,
          _maxScale,
        )
        ..clockRotation = _startRotation + details.rotation;
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = clock.now();
    return FilterSkeleton(
      child: Positioned.fill(
        child: Align(
          alignment: const Alignment(0, 0.62),
          child: Transform.translate(
            offset: _data.clockOffset,
            child: Transform.rotate(
              angle: _data.clockRotation,
              child: Transform.scale(
                scale: _data.clockScale,
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: {
                    _EagerScaleGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          _EagerScaleGestureRecognizer
                        >(
                          _EagerScaleGestureRecognizer.new,
                          (recognizer) => recognizer
                            ..onStart = _onScaleStart
                            ..onUpdate = _onScaleUpdate,
                        ),
                  },
                  child: Padding(
                    // A larger touch target, like the emoji layer.
                    padding: const EdgeInsets.all(24),
                    child: DateTimeLabel(time: now),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Wins the gesture arena as soon as a finger lands on the clock, so moving it
/// does not swipe to the next filter.
class _EagerScaleGestureRecognizer extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolvePointer(event.pointer, GestureDisposition.accepted);
  }
}

/// The current time.
class DateTimeLabel extends StatelessWidget {
  const DateTimeLabel({required this.time, super.key});

  final DateTime time;

  @override
  Widget build(BuildContext context) {
    return Transform(
      alignment: Alignment.center,
      // The slight slant of old digital clocks.
      transform: Matrix4.skewX(-0.1),
      child: SegmentText(DateFormat('HH:mm').format(time), height: 64),
    );
  }
}

/// Digits, ":" and "." drawn as seven-segment shapes.
class SegmentText extends StatelessWidget {
  const SegmentText(
    this.text, {
    required this.height,
    this.thickness,
    this.color = Colors.white,
    super.key,
  });

  final String text;
  final double height;
  final double? thickness;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final painter = _SegmentPainter(
      text: text,
      height: height,
      thickness: thickness ?? height * 0.13,
      color: color,
    );
    return CustomPaint(size: painter.size, painter: painter);
  }
}

class _SegmentPainter extends CustomPainter {
  _SegmentPainter({
    required this.text,
    required this.height,
    required this.thickness,
    required this.color,
  });

  final String text;
  final double height;
  final double thickness;
  final Color color;

  /// Segments a to g: top, top right, bottom right, bottom, bottom left,
  /// top left, middle.
  static const _digits = {
    '0': 'abcdef',
    '1': 'bc',
    '2': 'abged',
    '3': 'abgcd',
    '4': 'fgbc',
    '5': 'afgcd',
    '6': 'afgedc',
    '7': 'abc',
    '8': 'abcdefg',
    '9': 'abcdfg',
  };

  double get _digitWidth => height * 0.56;
  double get _spacing => height * 0.14;

  /// A "1" only takes the width of its bars, so it leaves no visible gap.
  double _charWidth(String char) => switch (char) {
    '1' => thickness,
    _ when _digits.containsKey(char) => _digitWidth,
    _ => thickness,
  };

  Size get size {
    var width = 0.0;
    for (final char in text.split('')) {
      width += _charWidth(char) + _spacing;
    }
    return Size(width - _spacing, height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    var x = 0.0;
    for (final char in text.split('')) {
      final segments = _digits[char];
      if (segments != null) {
        for (final segment in segments.split('')) {
          canvas.drawPath(_segment(segment, x, _charWidth(char)), paint);
        }
      } else if (char == ':') {
        for (final y in [height * 0.3, height * 0.7]) {
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(x + thickness / 2, y),
              width: thickness,
              height: thickness,
            ),
            paint,
          );
        }
      } else if (char == '.') {
        canvas.drawRect(
          Rect.fromLTWH(x, height - thickness, thickness, thickness),
          paint,
        );
      }
      x += _charWidth(char) + _spacing;
    }
  }

  Path _segment(String segment, double x0, double width) {
    final t = thickness;
    final gap = t * 0.18;
    final left = x0 + t / 2;
    final right = x0 + width - t / 2;
    final top = t / 2;
    final middle = height / 2;
    final bottom = height - t / 2;
    return switch (segment) {
      'a' => _horizontal(left + gap, right - gap, top),
      'g' => _horizontal(left + gap, right - gap, middle),
      'd' => _horizontal(left + gap, right - gap, bottom),
      'f' => _vertical(left, top + gap, middle - gap),
      'e' => _vertical(left, middle + gap, bottom - gap),
      'b' => _vertical(right, top + gap, middle - gap),
      _ => _vertical(right, middle + gap, bottom - gap),
    };
  }

  /// A bar with pointed ends, from [x1] to [x2] around [y].
  Path _horizontal(double x1, double x2, double y) {
    final h = thickness / 2;
    return Path()
      ..moveTo(x1, y)
      ..lineTo(x1 + h, y - h)
      ..lineTo(x2 - h, y - h)
      ..lineTo(x2, y)
      ..lineTo(x2 - h, y + h)
      ..lineTo(x1 + h, y + h)
      ..close();
  }

  /// A bar with pointed ends, from [y1] to [y2] around [x].
  Path _vertical(double x, double y1, double y2) {
    final h = thickness / 2;
    return Path()
      ..moveTo(x, y1)
      ..lineTo(x + h, y1 + h)
      ..lineTo(x + h, y2 - h)
      ..lineTo(x, y2)
      ..lineTo(x - h, y2 - h)
      ..lineTo(x - h, y1 + h)
      ..close();
  }

  @override
  bool shouldRepaint(_SegmentPainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.height != height ||
      oldDelegate.thickness != thickness ||
      oldDelegate.color != color;
}

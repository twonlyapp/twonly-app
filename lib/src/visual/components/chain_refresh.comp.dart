import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';

/// Pull to refresh with the app's logo, two chain links. Pulling the list
/// down pulls the links apart, until the chain breaks and [onRefresh]
/// starts. While it runs, the links circle each other looking for the way
/// back; once it is done they snap together and the list slides back up.
///
/// The list itself moves, so [child] must overscroll at its top: give it
/// [ChainRefresh.physics].
class ChainRefresh extends StatefulWidget {
  const ChainRefresh({
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
    super.key,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// Where the list's content starts, below a header floating over it. The
  /// logo shows in the gap opening up below this.
  final double edgeOffset;

  /// Lets the list be pulled down past its top on every platform.
  static const ScrollPhysics physics = BouncingScrollPhysics(
    parent: AlwaysScrollableScrollPhysics(),
  );

  @override
  State<ChainRefresh> createState() => _ChainRefreshState();
}

enum _Phase { idle, loading, joining, collapsing }

class _ChainRefreshState extends State<ChainRefresh>
    with SingleTickerProviderStateMixin {
  /// How far the list must be pulled for the chain to break.
  static const double _breakExtent = 110;

  /// The gap kept open while refreshing.
  static const double _holdExtent = 84;

  // Timeline, in seconds.
  static const double _snapDuration = 0.45;
  static const double _minLoading = 0.9;
  static const double _slamAt = 0.38;
  static const double _joinDuration = 0.75;
  static const double _collapseDuration = 0.35;

  final _repaint = _Repaint();
  late final Ticker _ticker = createTicker(_tick);

  _Phase _phase = _Phase.idle;
  double _overscroll = 0;
  double _now = 0;

  /// Only after the list is back at its top can the chain break again, so
  /// a pull still held after one refresh does not start the next.
  bool _armed = true;
  bool _refreshDone = false;
  bool _slammed = false;
  double _brokeAt = 0;
  double _joinAt = 0;
  double _collapseAt = 0;
  _Pose _joinFrom = _Pose.rest;
  bool _reduceMotion = false;

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  /// Follows the list's overscroll, also from its metrics, so a list
  /// swapped for another does not leave a stale one behind.
  bool _onScroll(int depth, ScrollMetrics metrics, {required bool dragging}) {
    if (depth != 0 || metrics.axisDirection != AxisDirection.down) {
      return false;
    }
    final over = math.max<double>(
      0,
      metrics.minScrollExtent - metrics.pixels,
    );
    if (over != _overscroll) {
      _overscroll = over;
      _wake();
    }
    if (over == 0 && _phase == _Phase.idle) _armed = true;
    // Only a drag breaks the chain, not a fling bouncing off the top.
    if (dragging && _phase == _Phase.idle && _armed && over >= _breakExtent) {
      _break();
    }
    return false;
  }

  void _break() {
    _phase = _Phase.loading;
    _armed = false;
    _refreshDone = false;
    _slammed = false;
    _brokeAt = _now;
    unawaited(HapticFeedback.heavyImpact());
    unawaited(_runRefresh());
  }

  Future<void> _runRefresh() async {
    try {
      await widget.onRefresh();
    } catch (e) {
      Log.error('pull to refresh failed: $e');
    } finally {
      _refreshDone = true;
    }
  }

  void _wake() {
    if (!_ticker.isActive) {
      _now = 0;
      _ticker.start();
    }
    _repaint.ping();
  }

  void _tick(Duration elapsed) {
    _now = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    switch (_phase) {
      case _Phase.idle:
        if (_overscroll == 0) {
          _ticker.stop();
        }
      case _Phase.loading:
        if (_refreshDone && _now - _brokeAt >= _minLoading) {
          _joinFrom = _loadingPose(_now - _brokeAt);
          _joinAt = _now;
          _phase = _Phase.joining;
        }
      case _Phase.joining:
        final t = _now - _joinAt;
        if (!_slammed && t >= _slamAt) {
          _slammed = true;
          unawaited(HapticFeedback.lightImpact());
        }
        if (t >= _joinDuration) {
          _collapseAt = _now;
          _phase = _Phase.collapsing;
        }
      case _Phase.collapsing:
        if (_now - _collapseAt >= _collapseDuration) {
          _phase = _Phase.idle;
          _armed = _overscroll == 0;
        }
    }
    _repaint.ping();
  }

  /// The gap held open below the list's top, apart from its overscroll.
  double get _hold => switch (_phase) {
    _Phase.idle => 0,
    _Phase.loading || _Phase.joining => _holdExtent,
    _Phase.collapsing =>
      _holdExtent *
          (1 -
              Curves.easeInOutCubic.transform(
                _progress(_now - _collapseAt, _collapseDuration),
              )),
  };

  /// How far the list is moved down on top of its own overscroll. Takes
  /// over smoothly as the list springs back, so the gap never jumps.
  double get _shift => math.max(0, _hold - _overscroll);

  _Frame _frame() {
    final gap = _shift + _overscroll;
    switch (_phase) {
      case _Phase.idle:
        final p = _armed ? _progress(_overscroll, _breakExtent) : 0.0;
        final shake = p > 0.65 && !_reduceMotion
            ? math.pow((p - 0.65) / 0.35, 2).toDouble() * 14
            : 0.0;
        return _Frame(
          gap: gap,
          pose: _Pose(
            sep: 120 * math.pow(p, 1.5).toDouble(),
            twist: 0.18 * p,
            angle: 0,
            scale: 0.55 + 0.45 * Curves.easeOut.transform(p),
            shake: Offset(
              math.sin(_now * 71) * shake,
              math.sin(_now * 53 + 1) * shake,
            ),
          ),
          opacity: _progress(_overscroll - 8, 30),
          charge: p * p * p,
        );
      case _Phase.loading:
        final s = _now - _brokeAt;
        return _Frame(
          gap: gap,
          pose: _loadingPose(s),
          opacity: 1,
          charge: 1,
          burst: s < 0.6 ? s / 0.6 : null,
          trail: _progress(s - _snapDuration, 0.3),
          trailAngle: _orbitAngle(s) * 1.6,
        );
      case _Phase.joining:
        final t = _now - _joinAt;
        final a = _progress(t, _slamAt);
        final from = _joinFrom;
        // At least a quarter turn on, to land upright.
        final upright =
            (from.angle / (2 * math.pi) + 0.25).ceilToDouble() * 2 * math.pi;
        final b = _progress(t - _slamAt, _joinDuration - _slamAt);
        return _Frame(
          gap: gap,
          pose: _Pose(
            sep: from.sep * (1 - Curves.easeInCubic.transform(a)),
            twist: from.twist * (1 - Curves.easeInOutCubic.transform(a)),
            angle:
                from.angle +
                (upright - from.angle) * Curves.easeOutCubic.transform(a),
            scale: t < _slamAt
                ? 1
                : 1 + 0.25 * math.sin(b * math.pi * 2.5) * (1 - b),
          ),
          opacity: 1,
          charge: 1,
          trail: 1 - a,
          trailAngle: (from.angle + (upright - from.angle) * a) * 1.6,
          ripple: t < _slamAt ? null : b,
        );
      case _Phase.collapsing:
        final c = _progress(_now - _collapseAt, _collapseDuration);
        return _Frame(
          gap: gap,
          pose: _Pose.rest.copyWithScale(1 - 0.3 * c),
          opacity: 1 - c,
          charge: 1,
        );
    }
  }

  /// The links flying apart at the break, then circling each other.
  _Pose _loadingPose(double s) {
    if (s < _snapDuration) {
      final k = Curves.easeOutBack.transform(s / _snapDuration);
      return _Pose(
        sep: 120 + 120 * k,
        twist: 0.18 + 0.37 * k,
        angle: 0,
        scale: 1,
      );
    }
    final u = s - _snapDuration;
    final breathe = math.cos(u * 2 * math.pi / 1.1);
    return _Pose(
      sep: 170 + 70 * breathe,
      twist: 0.4 + 0.15 * breathe,
      angle: _orbitAngle(s),
      scale: 1,
    );
  }

  /// Speeds up from rest to a turn every 1.3 seconds.
  double _orbitAngle(double s) {
    final u = math.max<double>(0, s - _snapDuration);
    return 2 * math.pi / 1.3 * u * u / (u + 0.35);
  }

  static double _progress(double value, double over) =>
      (value / over).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // Behind the list, so it shows only in the gap opening above it.
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ChainPainter(
                repaint: _repaint,
                frame: _frame,
                edgeOffset: widget.edgeOffset,
                idleColor: colors.onSurface.withValues(alpha: 0.45),
                color: colors.primary,
              ),
            ),
          ),
        ),
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) => _onScroll(n.depth, n.metrics, dragging: false),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) => _onScroll(
              n.depth,
              n.metrics,
              dragging: n is ScrollUpdateNotification && n.dragDetails != null,
            ),
            // Always wrapped, even when not moved: wrapping it only then
            // would rebuild the list, losing its scroll and the drag.
            child: AnimatedBuilder(
              animation: _repaint,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, _shift),
                child: child,
              ),
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}

class _Repaint extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// Where the two links are, in the logo's 640 by 640 viewbox.
class _Pose {
  const _Pose({
    required this.sep,
    required this.twist,
    required this.angle,
    required this.scale,
    this.shake = Offset.zero,
  });

  static const rest = _Pose(sep: 0, twist: 0, angle: 0, scale: 1);

  /// How far each link is pulled out along the chain.
  final double sep;

  /// How far each link is turned about its own middle, unhooking it.
  final double twist;

  /// The turn of the whole logo.
  final double angle;
  final double scale;
  final Offset shake;

  _Pose copyWithScale(double scale) =>
      _Pose(sep: sep, twist: twist, angle: angle, scale: scale, shake: shake);
}

class _Frame {
  const _Frame({
    required this.gap,
    required this.pose,
    required this.opacity,
    required this.charge,
    this.burst,
    this.trail = 0,
    this.trailAngle = 0,
    this.ripple,
  });

  /// Height of the gap above the list.
  final double gap;
  final _Pose pose;
  final double opacity;

  /// From the idle colour (0) to the brand colour (1).
  final double charge;

  /// Progress of the shards flying off at the break.
  final double? burst;

  /// Opacity of the comet circling the links while loading.
  final double trail;
  final double trailAngle;

  /// Progress of the ring spreading when the links snap together.
  final double? ripple;
}

class _ChainPainter extends CustomPainter {
  _ChainPainter({
    required Listenable repaint,
    required this.frame,
    required this.edgeOffset,
    required this.idleColor,
    required this.color,
  }) : super(repaint: repaint);

  final _Frame Function() frame;
  final double edgeOffset;
  final Color idleColor;
  final Color color;

  static const double _logoSize = 44;
  static const _center = Offset(320, 320);

  // Each link turns about its own middle.
  static const _upperPivot = Offset(416, 288);
  static const _lowerPivot = Offset(224, 352);

  // Along the chain, towards the upper right.
  static const _along = Offset(math.sqrt1_2, -math.sqrt1_2);

  static final Path _upper = _parsePath(
    'M451.5 160C434.9 160 418.8 164.5 404.7 172.7C388.9 156.7 370.5 143.3 '
    '350.2 133.2C378.4 109.2 414.3 96 451.5 96C537.9 96 608 166 608 252.5C608 '
    '294 591.5 333.8 562.2 363.1L491.1 434.2C461.8 463.5 422 480 380.5 '
    '480C294.1 480 224 410 224 323.5C224 322 224 320.5 224.1 319C224.6 301.3 '
    '239.3 287.4 257 287.9C274.7 288.4 288.6 303.1 288.1 320.8C288.1 321.7 '
    '288.1 322.6 288.1 323.4C288.1 374.5 329.5 415.9 380.6 415.9C405.1 415.9 '
    '428.6 406.2 446 388.8L517.1 317.7C534.4 300.4 544.2 276.8 544.2 '
    '252.3C544.2 201.2 502.8 159.8 451.7 159.8z',
  );

  static final Path _lower = _parsePath(
    'M307.2 237.3C305.3 236.5 303.4 235.4 301.7 234.2C289.1 227.7 274.7 224 '
    '259.6 224C235.1 224 211.6 233.7 194.2 251.1L123.1 322.2C105.8 339.5 96 '
    '363.1 96 387.6C96 438.7 137.4 480.1 188.5 480.1C205 480.1 221.1 475.7 '
    '235.2 467.5C251 483.5 269.4 496.9 289.8 507C261.6 530.9 225.8 544.2 188.5 '
    '544.2C102.1 544.2 32 474.2 32 387.7C32 346.2 48.5 306.4 77.8 277.1L148.9 '
    '206C178.2 176.7 218 160.2 259.5 160.2C346.1 160.2 416 230.8 416 '
    '317.1C416 318.4 416 319.7 416 321C415.6 338.7 400.9 352.6 383.2 '
    '352.2C365.5 351.8 351.6 337.1 352 319.4C352 318.6 352 317.9 352 '
    '317.1C352 283.4 334 253.8 307.2 237.5z',
  );

  /// Directions and spin of the shards, fixed so each break looks alike.
  static final List<(double, double, double)> _shards = () {
    final random = math.Random(7);
    return [
      for (var i = 0; i < 10; i++)
        (
          i * 2 * math.pi / 10 + random.nextDouble() * 0.5,
          0.6 + random.nextDouble() * 0.6,
          (random.nextDouble() - 0.5) * 12,
        ),
    ];
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame();
    if (f.gap <= 0 || f.opacity <= 0) return;
    final pose = f.pose;
    final tint = Color.lerp(idleColor, color, f.charge)!;
    final paint = Paint()
      ..color = tint.withValues(alpha: tint.a * f.opacity)
      ..isAntiAlias = true;

    canvas
      ..save()
      ..translate(size.width / 2, edgeOffset + f.gap / 2)
      ..scale(_logoSize / 640 * pose.scale);
    // From here on in viewbox units, centred on the logo.

    if (f.trail > 0) _paintTrail(canvas, f);
    if (f.ripple case final ripple?) _paintRipple(canvas, ripple, f.opacity);
    if (f.burst case final burst?) _paintBurst(canvas, burst);

    canvas
      ..rotate(pose.angle)
      ..translate(-_center.dx, -_center.dy);
    _paintLink(
      canvas,
      _upper,
      _upperPivot,
      _along * pose.sep + pose.shake,
      pose.twist,
      paint,
    );
    _paintLink(
      canvas,
      _lower,
      _lowerPivot,
      -_along * pose.sep - pose.shake,
      pose.twist,
      paint,
    );
    canvas.restore();
  }

  void _paintLink(
    Canvas canvas,
    Path path,
    Offset pivot,
    Offset offset,
    double twist,
    Paint paint,
  ) {
    canvas
      ..save()
      ..translate(offset.dx + pivot.dx, offset.dy + pivot.dy)
      ..rotate(-twist)
      ..translate(-pivot.dx, -pivot.dy)
      ..drawPath(path, paint)
      ..restore();
  }

  /// A comet circling the links.
  void _paintTrail(Canvas canvas, _Frame f) {
    const radius = 430.0;
    const sweep = 2.2;
    final rect = Rect.fromCircle(center: Offset.zero, radius: radius);
    final head = f.trailAngle;
    final shader = SweepGradient(
      endAngle: sweep,
      colors: [
        color.withValues(alpha: 0),
        color.withValues(alpha: 0.55 * f.trail * f.opacity),
      ],
      transform: GradientRotation(head - sweep),
    ).createShader(rect);
    canvas
      ..drawArc(
        rect,
        head - sweep,
        sweep,
        false,
        Paint()
          ..shader = shader
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 34,
      )
      // The bright head.
      ..drawCircle(
        Offset(math.cos(head), math.sin(head)) * radius,
        26,
        Paint()..color = color.withValues(alpha: f.trail * f.opacity),
      );
  }

  /// A flash where the links tore apart, and shards flying off.
  void _paintBurst(Canvas canvas, double t) {
    final flash = _clamp(t / 0.4);
    if (flash < 1) {
      canvas.drawCircle(
        Offset.zero,
        60 + 200 * Curves.easeOut.transform(flash),
        Paint()..color = color.withValues(alpha: 0.35 * (1 - flash)),
      );
    }
    final travel = Curves.easeOutCubic.transform(t);
    final fade = 1 - t * t;
    final shard = Path()
      ..moveTo(0, -22)
      ..lineTo(14, 12)
      ..lineTo(-12, 16)
      ..close();
    final paint = Paint()..color = color.withValues(alpha: fade);
    for (final (direction, speed, spin) in _shards) {
      final distance = 40 + 420 * speed * travel;
      canvas
        ..save()
        ..translate(
          math.cos(direction) * distance,
          math.sin(direction) * distance,
        )
        ..rotate(spin * t)
        ..scale(1 - 0.5 * t)
        ..drawPath(shard, paint)
        ..restore();
    }
  }

  /// A ring spreading from the links as they lock together.
  void _paintRipple(Canvas canvas, double t, double opacity) {
    final eased = Curves.easeOutCubic.transform(t);
    canvas
      ..drawCircle(
        Offset.zero,
        300 + 500 * eased,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 40 * (1 - t) + 4
          ..color = color.withValues(alpha: 0.6 * (1 - t) * opacity),
      )
      ..drawCircle(
        Offset.zero,
        260 + 160 * eased,
        Paint()
          ..color = color.withValues(alpha: 0.08 * (1 - t) * opacity)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 60),
      );
  }

  static double _clamp(double v) => v.clamp(0.0, 1.0);

  @override
  bool shouldRepaint(_ChainPainter old) =>
      old.edgeOffset != edgeOffset ||
      old.idleColor != idleColor ||
      old.color != color;
}

/// Reads the absolute moves, lines and cubic curves the logo's paths use.
Path _parsePath(String data) {
  final tokens = RegExp(
    r'[A-Za-z]|-?\d*\.?\d+',
  ).allMatches(data).map((m) => m[0]!).toList();
  final path = Path();
  var i = 0;
  var command = 'M';
  double next() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (RegExp('[A-Za-z]').hasMatch(tokens[i])) {
      command = tokens[i++];
    }
    switch (command) {
      case 'M':
        path.moveTo(next(), next());
        command = 'L';
      case 'L':
        path.lineTo(next(), next());
      case 'C':
        path.cubicTo(next(), next(), next(), next(), next(), next());
      case 'Z' || 'z':
        path.close();
      default:
        throw ArgumentError('Unsupported path command $command');
    }
  }
  return path;
}

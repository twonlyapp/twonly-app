import 'dart:async';

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FingerGlowPainter, HomeNavigationBar, selectedIndicatorColor;

/// Reacts to a finger like the menu bar: swells a little on the same
/// spring, lights up under the finger and hands the press to [builder], so
/// icons can pop. Uses raw pointer events, so it never competes with the
/// gesture detectors around it.
class SpringPress extends StatefulWidget {
  const SpringPress({
    required this.child,
    this.builder,
    this.radius = 0,
    this.swell = 0.06,
    this.glow = true,
    this.enabled = true,
    super.key,
  });

  final Widget child;

  /// Wraps [child] with the current press, from 0 at rest to about 1.
  final Widget Function(BuildContext context, double press, Widget child)?
  builder;

  /// Corner radius of the glow's clip.
  final double radius;

  /// How much bigger it gets while pressed.
  final double swell;
  final bool glow;
  final bool enabled;

  @override
  State<SpringPress> createState() => SpringPressState();
}

class SpringPressState extends State<SpringPress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );
  int _pointers = 0;
  double? _fingerX;

  @override
  void didUpdateWidget(SpringPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _pointers = 0;
      _springTo(0);
    }
  }

  @override
  void dispose() {
    _pointers = 0;
    _press.dispose();
    super.dispose();
  }

  void _springTo(double target) {
    _press.animateWith(
      SpringSimulation(
        HomeNavigationBar.pressSpring,
        _press.value,
        target,
        _press.velocity,
      ),
    );
  }

  void _onDown(PointerDownEvent event) {
    if (!mounted || !widget.enabled) return;
    _pointers++;
    setState(() => _fingerX = event.localPosition.dx);
    _springTo(1);
  }

  void _onMove(PointerMoveEvent event) {
    if (_pointers == 0) return;
    setState(() => _fingerX = event.localPosition.dx);
  }

  void _onUp(PointerEvent event) {
    if (_pointers == 0) return;
    _pointers--;
    if (_pointers == 0) _springTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final glowColor = context.color.primary;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: AnimatedBuilder(
        animation: _press,
        child: widget.child,
        builder: (context, child) {
          final press = _press.value;
          final pressed = press.clamp(0.0, 1.0);
          final content =
              widget.builder?.call(context, press, child!) ?? child!;
          final fingerX = _fingerX;
          final glowing = widget.glow && fingerX != null && pressed >= 0.01;
          // Always the same tree: switching shape as the finger lands would
          // rebuild the child mid-tap, and a text field inside would lose
          // the tap that should focus it.
          return Transform.scale(
            scale: 1 + widget.swell * press,
            child: Stack(
              children: [
                content,
                Positioned.fill(
                  child: IgnorePointer(
                    child: glowing
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(widget.radius),
                            child: CustomPaint(
                              painter: FingerGlowPainter(
                                x: fingerX,
                                color: glowColor.withAlpha(
                                  (pressed * 46).round(),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Eases like a softly damped spring, the motion of the menu bar: quick to
/// start, a touch past the end, then settling.
class SpringCurve extends Curve {
  const SpringCurve();

  static final _simulation = SpringSimulation(
    const SpringDescription(mass: 1, stiffness: 300, damping: 26),
    0,
    1,
    0,
  );

  /// Long enough for the spring to have come to rest.
  static const _seconds = 0.42;

  @override
  double transformInternal(double t) => _simulation.x(t * _seconds);
}

/// Lifts and swells an icon toward the finger, like the menu bar's icons.
Widget popIcon(BuildContext context, double press, Widget child) {
  return Transform.translate(
    offset: Offset(0, -3 * press),
    child: Transform.scale(scale: 1 + 0.22 * press, child: child),
  );
}

/// Press feedback for round glass buttons: the button gives way under the
/// finger, shrinking a little while the whole circle fills evenly with the
/// selection color, and springs back on release. [SpringPress] suits the
/// wide menu bar, where a glow follows the finger; on a small circle that
/// glow lit only half of it.
class GlassPress extends StatefulWidget {
  const GlassPress({required this.child, this.enabled = true, super.key});

  final Widget child;
  final bool enabled;

  @override
  State<GlassPress> createState() => _GlassPressState();
}

class _GlassPressState extends State<GlassPress> {
  /// A quick tap still shows the press for at least this long.
  static const _minPress = Duration(milliseconds: 110);

  int _pointers = 0;
  bool _pressed = false;
  DateTime? _downAt;
  Timer? _release;

  @override
  void didUpdateWidget(GlassPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _pointers = 0;
      _setPressed(false);
    }
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  void _setPressed(bool pressed) {
    _release?.cancel();
    if (pressed != _pressed && mounted) setState(() => _pressed = pressed);
  }

  void _onDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _pointers++;
    _downAt = DateTime.now();
    _setPressed(true);
  }

  void _onUp(PointerEvent event) {
    if (_pointers == 0) return;
    _pointers--;
    if (_pointers > 0) return;
    final held = DateTime.now().difference(_downAt ?? DateTime.now());
    if (held >= _minPress) {
      _setPressed(false);
    } else {
      _release?.cancel();
      _release = Timer(_minPress - held, () => _setPressed(false));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _onDown,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: AnimatedScale(
        scale: _pressed ? 0.9 : 1,
        duration: Duration(milliseconds: _pressed ? 100 : 320),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: Stack(
          alignment: Alignment.center,
          children: [
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _pressed ? 1 : 0,
                  duration: Duration(milliseconds: _pressed ? 60 : 260),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: selectedIndicatorColor(context),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

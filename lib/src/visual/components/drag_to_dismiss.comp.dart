import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// Lets the user pull a full screen viewer down to close it, as in the
/// memories viewer: the content follows the finger and shrinks a little while
/// [backgroundColor] fades, so the screen below shows through. That needs a
/// route that is not opaque.
///
/// Letting go far enough down, or with a downward flick, calls [onDismissed];
/// anything less springs back. Only vertical drags are taken, so taps and
/// horizontal swipes still reach [child].
class DragToDismissComp extends StatefulWidget {
  const DragToDismissComp({
    required this.backgroundColor,
    required this.onDismissed,
    required this.child,
    this.enabled = true,
    super.key,
  });

  final Color backgroundColor;
  final VoidCallback onDismissed;
  final Widget child;

  /// Off while the content needs vertical drags itself, such as panning a
  /// zoomed image.
  final bool enabled;

  /// How far, in logical pixels, a slow drag must go before it closes.
  static const dismissDistance = 120.0;

  /// The downward speed, in logical pixels per second, of a closing flick.
  static const dismissVelocity = 700.0;

  @override
  State<DragToDismissComp> createState() => _DragToDismissCompState();
}

class _DragToDismissCompState extends State<DragToDismissComp>
    with SingleTickerProviderStateMixin {
  late final AnimationController _springBack = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..addListener(_onSpringBack);
  double _offset = 0;
  double _springBackFrom = 0;
  bool _dismissed = false;

  @override
  void didUpdateWidget(covariant DragToDismissComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Turned off in the middle of a drag, which then never ends: a second
    // finger started to zoom.
    if (oldWidget.enabled && !widget.enabled && _offset > 0 && !_dismissed) {
      _startSpringBack();
    }
  }

  @override
  void dispose() {
    _springBack.dispose();
    super.dispose();
  }

  void _onSpringBack() {
    setState(() {
      _offset =
          _springBackFrom *
          (1 - Curves.easeOutCubic.transform(_springBack.value));
    });
  }

  void _onDragStart(DragStartDetails details) {
    _springBack.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_dismissed) return;
    // Pulling up past the start does nothing.
    setState(() => _offset = max(0, _offset + details.primaryDelta!));
  }

  void _onDragEnd(DragEndDetails details) {
    if (_dismissed) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_offset > 0 &&
        (_offset >= DragToDismissComp.dismissDistance ||
            velocity >= DragToDismissComp.dismissVelocity)) {
      _dismissed = true;
      widget.onDismissed();
      return;
    }
    _startSpringBack();
  }

  void _startSpringBack() {
    _springBackFrom = _offset;
    _springBack.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    // Half a screen down, the background is gone and the content at 80 %.
    final progress = height == 0 ? 0.0 : (_offset / (height / 2)).clamp(0, 1);
    final background = widget.backgroundColor;
    return GestureDetector(
      onVerticalDragStart: widget.enabled ? _onDragStart : null,
      onVerticalDragUpdate: widget.enabled ? _onDragUpdate : null,
      onVerticalDragEnd: widget.enabled ? _onDragEnd : null,
      child: ColoredBox(
        color: background.withValues(alpha: background.a * (1 - progress)),
        child: Transform.translate(
          offset: Offset(0, _offset),
          child: Transform.scale(
            scale: 1 - 0.2 * progress,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Keeps the app still while the user swipes back from a screen edge.
///
/// Android only takes a back swipe over once the finger has moved a little.
/// Until then the app gets the touch as well, so the pages and lists below
/// started to scroll and jumped back. The strips over the system's gesture
/// edges claim such sideways swipes first. Taps and vertical scrolling that
/// start there still reach [child].
class BackGestureGuard extends StatelessWidget {
  const BackGestureGuard({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Both are zero with the three button navigation.
    final insets = defaultTargetPlatform == TargetPlatform.android
        ? MediaQuery.systemGestureInsetsOf(context)
        : EdgeInsets.zero;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        // Above the child, as the topmost widget sees a touch first and so
        // wins when a list would claim it with the very same movement.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: insets.left,
          child: const _EdgeStrip(),
        ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: insets.right,
          child: const _EdgeStrip(),
        ),
      ],
    );
  }
}

class _EdgeStrip extends StatelessWidget {
  const _EdgeStrip();

  @override
  Widget build(BuildContext context) {
    final gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: {
        _BackSwipeRecognizer:
            GestureRecognizerFactoryWithHandlers<_BackSwipeRecognizer>(
              _BackSwipeRecognizer.new,
              (recognizer) => recognizer.gestureSettings = gestureSettings,
            ),
      },
    );
  }
}

/// Wins a touch that moves sideways and does nothing with it. The decision
/// matches the system's: the larger direction counts once it exceeds the
/// touch slop.
class _BackSwipeRecognizer extends OneSequenceGestureRecognizer {
  _BackSwipeRecognizer() : super(supportedDevices: {PointerDeviceKind.touch});

  Offset? _start;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _start == null && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _start = event.position;
  }

  @override
  void handleEvent(PointerEvent event) {
    final start = _start;
    if (event is PointerMoveEvent && start != null) {
      final moved = event.position - start;
      final dx = moved.dx.abs();
      final dy = moved.dy.abs();
      final slop = computeHitSlop(event.kind, gestureSettings);
      if (dx > slop && dx > dy) {
        resolve(GestureDisposition.accepted);
      } else if (dy > slop) {
        resolve(GestureDisposition.rejected);
      }
    }
    stopTrackingIfPointerNoLongerDown(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _start = null;
    // Lets a tap below win, no-op if the swipe was already decided.
    resolve(GestureDisposition.rejected);
  }

  @override
  String get debugDescription => 'back swipe';
}

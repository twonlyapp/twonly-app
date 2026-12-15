import 'package:flutter/material.dart';

/// Paint the picker surface under system navigation while keeping the chat
/// canvas and the reserved bottom inset stable during keyboard transitions.
class ChatBodySafeArea extends StatelessWidget {
  const ChatBodySafeArea({
    required this.showingPicker,
    required this.child,
    this.floatingTop = false,
    this.floatingBottom = false,
    super.key,
  });
  final bool showingPicker;
  final Widget child;

  /// Whether the body reaches under the system navigation while no picker
  /// is open, for content that floats there and keeps clear of it itself,
  /// such as the chat composer. Messages then scroll on to the screen's
  /// edge instead of stopping at a solid strip.
  final bool floatingBottom;

  /// Whether the body reaches under the status bar, for a header that
  /// floats there, such as the chat's.
  final bool floatingTop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: showingPicker
          ? theme.colorScheme.surfaceContainer
          : theme.scaffoldBackgroundColor,
      child: SafeArea(
        top: !floatingTop,
        bottom: showingPicker || !floatingBottom,
        maintainBottomViewPadding: showingPicker,
        child: ColoredBox(color: theme.scaffoldBackgroundColor, child: child),
      ),
    );
  }
}

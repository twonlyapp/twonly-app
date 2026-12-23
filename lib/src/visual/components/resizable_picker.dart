import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/emoji_picker/config.dart';

/// A picker that expands before scrolling its contents and shrinks once
/// the user scrolls back to the top. The handle can resize it at any time.
class ResizablePicker extends StatefulWidget {
  const ResizablePicker({
    required this.initialHeight,
    required this.resizeConfig,
    required this.backgroundColor,
    required this.handleLabel,
    required this.keyPrefix,
    required this.builder,
    this.alternateView,
    super.key,
  });

  final double? initialHeight;
  final ResizeConfig resizeConfig;
  final Color backgroundColor;
  final String handleLabel;
  final String keyPrefix;
  final Widget Function(ScrollController controller) builder;
  final Widget? alternateView;

  @override
  State<ResizablePicker> createState() => _ResizablePickerState();
}

class _ResizablePickerState extends State<ResizablePicker> {
  // Current height while the user is resizing the picker.
  double? _currentPickerHeight;

  late final ScrollController _scrollController = _expandingScrollController();

  // Handed to [ResizablePicker.alternateView] as its primary scroll controller, so
  // a vertical list in there (the sticker grid) expands the picker as well.
  // A separate instance: while switching views both grids are briefly
  // attached, and the emoji view reads `offset`, which needs a single position.
  late final ScrollController _alternateScrollController =
      _expandingScrollController();

  _ExpandingPickerScrollController _expandingScrollController() =>
      _ExpandingPickerScrollController(
        consumeScroll: _consumeResizeScroll,
        canExpand: () => _canExpand,
      );

  @override
  void didUpdateWidget(ResizablePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialHeight != widget.initialHeight ||
        context.findAncestorWidgetOfExactType<Offstage>()?.offstage == true) {
      _currentPickerHeight = null;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _alternateScrollController.dispose();
    super.dispose();
  }

  bool get _expandOnScroll =>
      widget.resizeConfig.enabled && widget.resizeConfig.expandOnScroll;

  bool get _canExpand {
    final initial = widget.initialHeight;
    return initial != null &&
        _expandOnScroll &&
        _height(initial) < _maximumPickerHeight(initial);
  }

  double _height(double initial) => (_currentPickerHeight ?? initial).clamp(
    initial,
    _maximumPickerHeight(initial),
  );

  /// Returns the part of the drag that remains for the scrollable content.
  double _resize(double initial, double delta) {
    final current = _height(initial);
    final next = (current + delta).clamp(
      initial,
      _maximumPickerHeight(initial),
    );
    if (next != current) setState(() => _currentPickerHeight = next);
    return delta - (next - current);
  }

  double _consumeResizeScroll(double offset) {
    final initial = widget.initialHeight;
    if (initial == null || !_expandOnScroll) return offset;
    return _resize(initial, offset);
  }

  @override
  Widget build(BuildContext context) {
    final content = ColoredBox(
      color: widget.backgroundColor,
      child: widget.alternateView == null
          ? widget.builder(_scrollController)
          : PrimaryScrollController(
              controller: _alternateScrollController,
              automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
              child: widget.alternateView!,
            ),
    );
    final initialHeight = widget.initialHeight;
    if (initialHeight == null) {
      return content;
    }
    if (!widget.resizeConfig.enabled) {
      return SizedBox(height: initialHeight, child: content);
    }

    return SizedBox(
      key: Key('${widget.keyPrefix}ResizableContainer'),
      height: _height(initialHeight),
      child: Column(
        children: [
          if (widget.resizeConfig.showDragHandle)
            _buildDragHandle(initialHeight),
          Expanded(child: content),
        ],
      ),
    );
  }

  Widget _buildDragHandle(double initialHeight) {
    final resizeConfig = widget.resizeConfig;
    final handleColor =
        resizeConfig.handleColor ?? Theme.of(context).colorScheme.outline;
    return DecoratedBox(
      key: Key('${widget.keyPrefix}DragHandleBackground'),
      decoration: BoxDecoration(
        color: widget.backgroundColor,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(resizeConfig.topBorderRadius),
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        child: Semantics(
          label: widget.handleLabel,
          onIncrease: () =>
              _resize(initialHeight, _maximumPickerHeight(initialHeight)),
          onDecrease: () =>
              _resize(initialHeight, -_maximumPickerHeight(initialHeight)),
          child: GestureDetector(
            key: Key('${widget.keyPrefix}DragHandle'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (details) =>
                _resize(initialHeight, -details.delta.dy),
            child: SizedBox(
              height: resizeConfig.handleHitAreaHeight,
              child: Center(
                child: Container(
                  key: Key('${widget.keyPrefix}DragIndicator'),
                  width: resizeConfig.handleWidth,
                  height: resizeConfig.handleHeight,
                  decoration: BoxDecoration(
                    color: handleColor,
                    borderRadius: BorderRadius.circular(
                      resizeConfig.handleBorderRadius,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _maximumPickerHeight(double initialHeight) {
    final mediaQuery = MediaQuery.maybeOf(context);
    final screenHeight = mediaQuery?.size.height ?? initialHeight;
    final safeHeight =
        screenHeight -
        (mediaQuery?.padding.top ?? 0) -
        (mediaQuery?.padding.bottom ?? 0);
    final resizeConfig = widget.resizeConfig;
    final configuredMaximum =
        resizeConfig.maxHeight ?? safeHeight * resizeConfig.maxHeightFactor;
    return configuredMaximum.clamp(
      initialHeight,
      safeHeight < initialHeight ? initialHeight : safeHeight,
    );
  }
}

/// Uses user scroll input to resize the picker before or after moving its
/// content.
class _ExpandingPickerScrollController extends ScrollController {
  _ExpandingPickerScrollController({
    required this.consumeScroll,
    required this.canExpand,
  });

  final double Function(double) consumeScroll;
  final bool Function() canExpand;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ExpandingPickerScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    consumeScroll: consumeScroll,
    canExpand: canExpand,
  );
}

class _ExpandingPickerScrollPosition extends ScrollPositionWithSingleContext {
  _ExpandingPickerScrollPosition({
    required super.physics,
    required super.context,
    required this.consumeScroll,
    required this.canExpand,
    super.oldPosition,
  });

  final double Function(double) consumeScroll;
  final bool Function() canExpand;

  @override
  void applyUserOffset(double delta) {
    _scrollOrResize(-delta, (offset) => super.applyUserOffset(-offset));
  }

  @override
  void pointerScroll(double delta) {
    _scrollOrResize(delta, super.pointerScroll);
  }

  /// Grows the picker before its content scrolls down, and shrinks it back
  /// once the content scrolled up to the top again.
  void _scrollOrResize(double offset, void Function(double) scroll) {
    if (offset < 0) {
      final double toTop = math.min(
        0,
        math.max(offset, minScrollExtent - pixels),
      );
      if (toTop != 0) scroll(toTop);
      offset -= toTop;
    }
    if (offset == 0) return;
    final remaining = consumeScroll(offset);
    if (remaining != 0) scroll(remaining);
  }

  @override
  void goBallistic(double velocity) {
    super.goBallistic(velocity > 0 && canExpand() ? 0 : velocity);
  }
}

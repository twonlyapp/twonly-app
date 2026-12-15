import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Calls [onHeight] after a frame in which its child changed height.
class HeightReporter extends SingleChildRenderObjectWidget {
  const HeightReporter({required this.onHeight, super.child, super.key});

  final ValueChanged<double> onHeight;

  @override
  RenderHeightReporter createRenderObject(BuildContext context) =>
      RenderHeightReporter(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderHeightReporter renderObject,
  ) {
    renderObject.onHeight = onHeight;
  }
}

class RenderHeightReporter extends RenderProxyBox {
  RenderHeightReporter(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    // Listeners may rebuild, which is not allowed in the middle of layout.
    SchedulerBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}

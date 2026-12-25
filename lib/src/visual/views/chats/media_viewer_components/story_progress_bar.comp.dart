import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// One segment per item of a story, filled for those already shown and the
/// one showing now. A playing video fills its segment as it plays.
class StoryProgressBar extends StatelessWidget {
  const StoryProgressBar({
    required this.count,
    required this.current,
    this.remaining,
    super.key,
  });

  final int count;

  /// The index of the item showing now.
  final int current;

  /// The share of the current video still to play, from 1 down to 0. Null
  /// for an image, whose segment is simply full.
  final ValueListenable<double>? remaining;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${current + 1}/$count',
      child: Row(
        children: [
          for (var index = 0; index < count; index++) ...[
            if (index > 0) const SizedBox(width: 4),
            Expanded(child: _segment(index)),
          ],
        ],
      ),
    );
  }

  Widget _segment(int index) {
    if (index != current || remaining == null) {
      return _Segment(fill: index <= current ? 1 : 0);
    }
    return ValueListenableBuilder<double>(
      valueListenable: remaining!,
      builder: (context, value, _) =>
          _Segment(fill: (1 - value).clamp(0.0, 1.0)),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.fill});

  final double fill;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0x66FFFFFF)),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: fill,
              child: const ColoredBox(color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

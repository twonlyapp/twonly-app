import 'dart:async';

import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:twonly/src/visual/helpers/scroll_to_item.dart';

class _PendingScroll extends ItemScrollController {
  bool attached = true;
  final pending = Completer<void>();
  int calls = 0;

  @override
  bool get isAttached => attached;

  @override
  Future<void> scrollTo({
    required int index,
    required Duration duration,
    double alignment = 0,
    Curve curve = Curves.linear,
    List<double> opacityAnimationWeights = const [40, 20, 40],
  }) {
    calls++;
    return pending.future;
  }
}

void main() {
  Future<void> scroll(_PendingScroll controller) => scrollToItemIfAttached(
    controller,
    index: 0,
    duration: const Duration(milliseconds: 150),
  );

  test(
    'an attached controller can lose its inner position asynchronously',
    () async {
      final controller = _PendingScroll();
      final scrolling = scroll(controller);
      controller.pending.completeError(StateError('No element'));
      await scrolling;
      expect(controller.calls, 1);
    },
  );

  test('a detached list does not start an animation', () async {
    final controller = _PendingScroll()..attached = false;
    await scroll(controller);
    expect(controller.calls, 0);
  });

  test('other animation failures are still reportable', () async {
    final controller = _PendingScroll();
    final error = StateError('unexpected animation failure');
    final scrolling = scroll(controller);
    controller.pending.completeError(error);
    await expectLater(scrolling, throwsA(same(error)));
  });
}

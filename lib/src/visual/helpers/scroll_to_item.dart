import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

/// A list can attach its public controller before its inner ScrollPosition,
/// or lose that position while an animation is pending.
Future<void> scrollToItemIfAttached(
  ItemScrollController controller, {
  required int index,
  required Duration duration,
  double alignment = 0,
}) async {
  if (!controller.isAttached) return;
  try {
    await controller.scrollTo(
      index: index,
      duration: duration,
      alignment: alignment,
    );
    // The third-party list reports its missing position as a StateError.
    // ignore: avoid_catching_errors
  } on StateError catch (error) {
    // Await the animation: this error is delivered on the returned Future.
    if (error.message != 'No element') rethrow;
  }
}

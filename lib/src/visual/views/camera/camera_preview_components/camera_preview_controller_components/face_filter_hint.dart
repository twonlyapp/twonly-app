import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/utils/misc.dart';

/// Says so when the selected filter needs more people than there are in the
/// picture, and for a moment that the rainbow needs an open mouth. Takes no
/// touches, so the camera below keeps its gestures.
class FaceFilterHint extends StatefulWidget {
  const FaceFilterHint({super.key});

  @override
  State<FaceFilterHint> createState() => _FaceFilterHintState();
}

class _FaceFilterHintState extends State<FaceFilterHint> {
  Timer? _mouthTimer;

  @override
  void initState() {
    super.initState();
    FaceFilterService.selected.addListener(_onSelected);
  }

  void _onSelected() {
    _mouthTimer?.cancel();
    _mouthTimer = null;
    if (FaceFilterService.selected.value == FaceFilterType.rainbow) {
      _mouthTimer = Timer(const Duration(seconds: 4), () {
        setState(() => _mouthTimer = null);
      });
    }
    // The listenable below was told first and may have built already.
    setState(() {});
  }

  @override
  void dispose() {
    FaceFilterService.selected.removeListener(_onSelected);
    _mouthTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      FaceFilterService.selected,
      FaceFilterService.people,
    ]),
    builder: (context, _) {
      final needed = FaceFilterService.selected.value.people;
      final found = FaceFilterService.people.value;
      final missing = needed > 1 && found < needed;
      final visible = missing || _mouthTimer != null;
      return IgnorePointer(
        child: ExcludeSemantics(
          excluding: !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: Duration(milliseconds: visible ? 900 : 200),
            // A face that is lost for a moment shows no hint.
            curve: visible ? const Interval(0.6, 1) : Curves.linear,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.appColor(AppColor.mediaScrim),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                child: Text(
                  // Stays while the hint fades out.
                  needed == 1
                      ? context.lang.faceFilterOpenMouth
                      : found == 0
                      ? context.lang.faceFilterNeedsTwoPeople
                      : context.lang.faceFilterNeedsOneMorePerson,
                  style: TextStyle(
                    color: context.appColor(AppColor.mediaForeground),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

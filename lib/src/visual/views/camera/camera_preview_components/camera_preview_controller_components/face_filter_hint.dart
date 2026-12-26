import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/utils/misc.dart';

/// Says so when the selected filter needs more people than there are in the
/// picture. Takes no touches, so the camera below keeps its gestures.
class FaceFilterHint extends StatelessWidget {
  const FaceFilterHint({super.key});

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
      return IgnorePointer(
        child: ExcludeSemantics(
          excluding: !missing,
          child: AnimatedOpacity(
            opacity: missing ? 1 : 0,
            duration: Duration(milliseconds: missing ? 900 : 200),
            // A face that is lost for a moment shows no hint.
            curve: missing ? const Interval(0.6, 1) : Curves.linear,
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
                // Not translated while the filters are a developer setting.
                child: Text(
                  found == 0
                      ? 'Get two people in the picture'
                      : 'One more person is needed',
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

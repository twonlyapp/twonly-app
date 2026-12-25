import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';

/// Full-screen white overlay used as a "flash" when taking selfies
/// with the front camera and flash enabled.
class CameraSelfieFlash extends StatelessWidget {
  const CameraSelfieFlash({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Container(
          color: context.appColor(AppColor.mediaForeground),
        ),
      ),
    );
  }
}

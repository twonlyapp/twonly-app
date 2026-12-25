import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// Camera and editor actions share the same SVGs across platforms.
abstract final class MediaIcons {
  static MyIcons dualCamera({required bool on}) =>
      on ? MyIcons.dualCameraFilled : MyIcons.dualCamera;

  static const MyIcons undo = MyIcons.undo;
  static const MyIcons redo = MyIcons.redo;
  static const MyIcons switchCamera = MyIcons.switchCamera;
  static const MyIcons microphoneOff = MyIcons.micOffRounded;
  static const MyIcons close = MyIcons.closeRounded;
  static const MyIcons confirm = MyIcons.checkRounded;
  static const MyIcons delete = MyIcons.deleteOutlineRounded;
  static const MyIcons text = MyIcons.textFieldsRounded;
  static const MyIcons draw = MyIcons.drawRounded;
  static const MyIcons emoji = MyIcons.addReactionOutlined;
  static const MyIcons eyedropper = MyIcons.colorizeRounded;
  static const MyIcons displayTime = MyIcons.timerOutlined;
  static const MyIcons loopVideo = MyIcons.repeatRounded;
  static const MyIcons playVideoOnce = MyIcons.repeatOneRounded;
  static const MyIcons trimVideo = MyIcons.contentCutRounded;
  static const MyIcons createSticker = MyIcons.selectAllRounded;

  static MyIcons flash({required bool on}) =>
      on ? MyIcons.flashOnRounded : MyIcons.flashOffRounded;

  static MyIcons hd({required bool on}) =>
      on ? MyIcons.hdRounded : MyIcons.hdOutlined;

  static MyIcons sendToWidget({required bool on}) =>
      on ? MyIcons.widgetsRounded : MyIcons.widgetsOutlined;

  static MyIcons location({required bool on, required bool searching}) {
    if (searching) return MyIcons.locationSearchingRounded;
    return on ? MyIcons.locationOnRounded : MyIcons.locationOnOutlined;
  }

  static MyIcons audio({required bool on}) =>
      on ? MyIcons.volumeUpRounded : MyIcons.volumeOffRounded;
}

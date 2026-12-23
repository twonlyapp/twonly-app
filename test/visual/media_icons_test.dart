import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/media_icons.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    test('camera and editor use distinct SVG states on $platform', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(MediaIcons.switchCamera, MyIcons.switchCamera);
      expect(MediaIcons.flash(on: true), MyIcons.flashOnRounded);
      expect(MediaIcons.flash(on: false), MyIcons.flashOffRounded);
      expect(MediaIcons.hd(on: true), MyIcons.hdRounded);
      expect(MediaIcons.hd(on: false), MyIcons.hdOutlined);
      expect(MediaIcons.loopVideo, MyIcons.repeatRounded);
      expect(MediaIcons.playVideoOnce, MyIcons.repeatOneRounded);
      expect(MediaIcons.createSticker, MyIcons.selectAllRounded);
      expect(MediaIcons.delete, MyIcons.deleteOutlineRounded);
      expect(
        MediaIcons.location(on: true, searching: true),
        MyIcons.locationSearchingRounded,
      );
    });
  }

  test('dual camera and history controls have distinct SVGs', () {
    expect(MediaIcons.dualCamera(on: true), MyIcons.dualCameraFilled);
    expect(MediaIcons.dualCamera(on: false), MyIcons.dualCamera);
    expect(MediaIcons.undo, MyIcons.undo);
    expect(MediaIcons.redo, MyIcons.redo);
  });
}

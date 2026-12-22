import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/visual/views/camera/media_icons.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Apple devices get the Cupertino icons', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(MediaIcons.switchCamera, CupertinoIcons.camera_rotate);
    expect(MediaIcons.flash(on: true), CupertinoIcons.bolt_fill);
    expect(MediaIcons.delete, CupertinoIcons.trash);
  });

  test('Android gets the Font Awesome icons', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(MediaIcons.switchCamera, FontAwesomeIcons.cameraRotate);
    expect(MediaIcons.flash(on: true), FontAwesomeIcons.bolt);
    expect(MediaIcons.delete, FontAwesomeIcons.trashCan);
  });

  test('Android falls back to Cupertino where Font Awesome has none', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(MediaIcons.flash(on: false), CupertinoIcons.bolt_slash_fill);
    expect(MediaIcons.playVideoOnce, CupertinoIcons.repeat_1);
    expect(MediaIcons.createSticker, CupertinoIcons.lasso);
  });
}

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// The icons of the camera and the image editor, matching the platform:
/// Cupertino (SF Symbols style) on Apple devices, Font Awesome elsewhere.
/// Where Font Awesome has no fitting icon, the Cupertino one is used on every
/// platform.
///
/// Each getter gives an [IconData] or a [FaIconData], as `ActionButton`
/// takes them.
abstract final class MediaIcons {
  static bool get _isApple => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => true,
    _ => false,
  };

  static Object _pick(IconData cupertino, [FaIconData? fontAwesome]) =>
      fontAwesome == null || _isApple ? cupertino : fontAwesome;

  // Camera

  static Object get switchCamera =>
      _pick(CupertinoIcons.camera_rotate, FontAwesomeIcons.cameraRotate);

  static Object dualCamera({required bool on}) => _pick(
    on
        ? CupertinoIcons.camera_on_rectangle_fill
        : CupertinoIcons.camera_on_rectangle,
    FontAwesomeIcons.pictureInPicture,
  );

  // Font Awesome has no slashed bolt.
  static Object flash({required bool on}) => on
      ? _pick(CupertinoIcons.bolt_fill, FontAwesomeIcons.bolt)
      : _pick(CupertinoIcons.bolt_slash_fill);

  static Object get microphoneOff =>
      _pick(CupertinoIcons.mic_slash_fill, FontAwesomeIcons.microphoneSlash);

  // Image editor

  static Object get close =>
      _pick(CupertinoIcons.xmark, FontAwesomeIcons.xmark);

  static Object get confirm =>
      _pick(CupertinoIcons.checkmark, FontAwesomeIcons.check);

  static Object get undo =>
      _pick(CupertinoIcons.arrow_uturn_left, FontAwesomeIcons.rotateLeft);

  static Object get redo =>
      _pick(CupertinoIcons.arrow_uturn_right, FontAwesomeIcons.rotateRight);

  static Object get delete =>
      _pick(CupertinoIcons.trash, FontAwesomeIcons.trashCan);

  static Object get text =>
      _pick(CupertinoIcons.textformat, FontAwesomeIcons.font);

  static Object get draw =>
      _pick(CupertinoIcons.scribble, FontAwesomeIcons.paintbrush);

  static Object get emoji =>
      _pick(CupertinoIcons.smiley, FontAwesomeIcons.faceSmile);

  static Object get eyedropper =>
      _pick(CupertinoIcons.eyedropper, FontAwesomeIcons.eyeDropper);

  static Object sendToWidget({required bool on}) => _pick(
    on ? CupertinoIcons.square_grid_2x2_fill : CupertinoIcons.square_grid_2x2,
    FontAwesomeIcons.tableCellsLarge,
  );

  static Object location({required bool on, required bool searching}) {
    if (searching) {
      return _pick(
        CupertinoIcons.location_circle,
        FontAwesomeIcons.locationCrosshairs,
      );
    }
    return _pick(
      on ? CupertinoIcons.location_fill : CupertinoIcons.location,
      FontAwesomeIcons.locationDot,
    );
  }

  static Object get displayTime =>
      _pick(CupertinoIcons.timer, FontAwesomeIcons.stopwatch);

  static Object get loopVideo =>
      _pick(CupertinoIcons.repeat, FontAwesomeIcons.repeat);

  // Font Awesome has no repeat-once icon.
  static Object get playVideoOnce => _pick(CupertinoIcons.repeat_1);

  static Object get trimVideo =>
      _pick(CupertinoIcons.scissors, FontAwesomeIcons.scissors);

  static Object audio({required bool on}) => on
      ? _pick(CupertinoIcons.speaker_2_fill, FontAwesomeIcons.volumeHigh)
      : _pick(CupertinoIcons.speaker_slash_fill, FontAwesomeIcons.volumeXmark);

  // Font Awesome has no lasso.
  static Object get createSticker => _pick(CupertinoIcons.lasso);
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:twonly/src/utils/log.dart';

/// The live face filters, numbered like `Filter` in
/// `rust/src/services/face_filter/mod.rs`.
enum FaceFilterType {
  none(null, 'No filter'),
  dog('dog', 'Dog'),
  bigEyes('big_eyes', 'Big eyes'),
  bigMouth('big_mouth', 'Big mouth'),
  beard('beard', 'Beard'),
  sunglasses('sunglasses', 'Sunglasses'),
  faceSwap('face_swap', 'Face swap', people: 2);

  const FaceFilterType(this._image, this.label, {this.people = 1});

  final String? _image;

  /// For screen readers. Not translated while the filters are a developer
  /// setting.
  final String label;

  /// How many people have to be in the picture.
  final int people;

  /// What the filter looks like, or null for no filter.
  String? get previewAsset =>
      _image == null ? null : 'assets/images/face_filters/$_image.webp';
}

/// Tells the camera which filter to draw. The faces are found on the device,
/// in the native camera code, before a frame is shown or recorded.
abstract final class FaceFilterService {
  static const _channel = MethodChannel('eu.twonly/face_filter');

  static bool _enabled = false;

  /// The filter the camera draws.
  static final ValueNotifier<FaceFilterType> selected = ValueNotifier(
    FaceFilterType.none,
  );

  /// How many people [selected] has found in the picture.
  static final ValueNotifier<int> people = ValueNotifier(0);

  static Future<void> _onCall(MethodCall call) async {
    if (call.method == 'people') people.value = call.arguments as int;
  }

  /// Prepares the next camera that is created for filters. On Android this
  /// cannot change while a camera exists.
  static Future<void> setEnabled({required bool enabled}) async {
    if (_enabled == enabled) return;
    _channel.setMethodCallHandler(_onCall);
    if (await _invoke('setEnabled', enabled)) _enabled = enabled;
  }

  static Future<void> select(FaceFilterType filter) async {
    if (!_enabled) return;
    selected.value = filter;
    await _invoke('select', filter.index);
  }

  static Future<bool> _invoke(String method, Object argument) async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    try {
      await _channel.invokeMethod<void>(method, argument);
      return true;
    } on PlatformException catch (error, stackTrace) {
      Log.warn('Face filter call failed: $method', error, stackTrace);
    } on MissingPluginException {
      // Tests and other engines have no camera.
    }
    return false;
  }
}

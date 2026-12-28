import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/utils/log.dart';

/// The live face filters, numbered like `Filter` in
/// `rust/src/services/face_filter/mod.rs`.
enum FaceFilterType {
  none(null),
  dog('dog'),
  bigEyes('big_eyes'),
  bigMouth('big_mouth'),
  beard('beard'),
  sunglasses('sunglasses'),
  faceSwap('face_swap', people: 2),
  devil('devil'),
  angel('angel'),
  clown('clown'),
  makeUp('make_up'),
  oldAge('old_age'),
  rainbow('rainbow'),
  ledVisor('led_visor');

  const FaceFilterType(this._image, {this.people = 1});

  final String? _image;

  /// How many people have to be in the picture.
  final int people;

  /// Whether an open mouth is needed to see all of it.
  bool get wantsOpenMouth => this == rainbow || this == ledVisor;

  /// For screen readers; no filter has no preview to name.
  String label(AppLocalizations lang) => switch (this) {
    none => '',
    dog => lang.faceFilterDog,
    bigEyes => lang.faceFilterBigEyes,
    bigMouth => lang.faceFilterBigMouth,
    beard => lang.faceFilterBeard,
    sunglasses => lang.faceFilterSunglasses,
    faceSwap => lang.faceFilterFaceSwap,
    devil => lang.faceFilterDevil,
    angel => lang.faceFilterAngel,
    clown => lang.faceFilterClown,
    makeUp => lang.faceFilterMakeUp,
    oldAge => lang.faceFilterOldAge,
    rainbow => lang.faceFilterRainbow,
    ledVisor => lang.faceFilterLedVisor,
  };

  /// What the filter looks like, or null for no filter.
  String? get previewAsset =>
      _image == null ? null : 'assets/images/face_filters/$_image.webp';
}

/// Tells the camera which filter to draw. The faces are found on the device,
/// in the native camera code, before a frame is shown or recorded.
abstract final class FaceFilterService {
  static const _channel = MethodChannel('eu.twonly/face_filter');

  static Future<bool>? _prepared;

  /// Whether this phone can draw filters, once [prepare] found out.
  static bool isAvailable = false;

  /// The filter the camera draws.
  static final ValueNotifier<FaceFilterType> selected = ValueNotifier(
    FaceFilterType.none,
  );

  /// How many people [selected] has found in the picture.
  static final ValueNotifier<int> people = ValueNotifier(0);

  static Future<void> _onCall(MethodCall call) async {
    if (call.method == 'people') people.value = call.arguments as int;
  }

  /// Has to be done before the first camera is created: on Android a camera
  /// only gets filters from the start.
  static Future<void> prepare() async {
    _channel.setMethodCallHandler(_onCall);
    isAvailable = await (_prepared ??= _invoke<bool>(
      'prepare',
    ).then((ready) => ready ?? false));
  }

  static Future<void> select(FaceFilterType filter) async {
    if (!isAvailable) return;
    selected.value = filter;
    await _invoke<void>('select', filter.index);
  }

  static Future<T?> _invoke<T>(String method, [Object? argument]) async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on PlatformException catch (error, stackTrace) {
      Log.warn('Face filter call failed: $method', error, stackTrace);
    } on MissingPluginException {
      // Tests and other engines have no camera.
    }
    return null;
  }
}

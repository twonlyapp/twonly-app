import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:twonly/core/user_config.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/log.dart';

class LocationMetadataService with WidgetsBindingObserver {
  static const _channel = MethodChannel('eu.twonly/location_metadata');
  static final _instance = LocationMetadataService();
  static StreamSubscription<void>? _userUpdates;

  /// Foreground startup never opens a permission sheet. Memories and the
  /// location filter share Rust's one-shot acquisition and short-lived
  /// coordinate cache.
  static void initialize() {
    if (_userUpdates != null) return;
    WidgetsBinding.instance.addObserver(_instance);
    _userUpdates = userService.onUserUpdated.listen((_) => _warmUp());
    unawaited(_warmUp());
  }

  static void dispose() {
    unawaited(_userUpdates?.cancel());
    _userUpdates = null;
    WidgetsBinding.instance.removeObserver(_instance);
  }

  static bool get _isForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  static Future<void> _warmUp() async {
    try {
      if (!_isForeground || !userService.isUserCreated) return;
      if (!usesLocation(userService.currentUser)) return;
      if (!await hasPrecisePermission()) return;
      if (!_isForeground) return;
      await RustApi.prewarmMemoryLocation();
    } on Object catch (error) {
      if (isBackgroundCancellation(error)) return;
      Log.warn('Could not warm up location: $error');
    }
  }

  /// Whether any setting needs the warmed location cache.
  static bool usesLocation(UserConfig user) =>
      user.storeLocationInMemories || user.locationFilter;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_warmUp());
  }

  /// Whether location is switched on for the whole device. A granted
  /// permission alone does not deliver a position while it is off.
  static Future<bool> isLocationEnabled() async =>
      await _channel.invokeMethod<bool>('isLocationEnabled') ?? true;

  /// The system's location switch on Android, the app's settings on iOS.
  static Future<bool> openLocationSettings() async =>
      await _channel.invokeMethod<bool>('openLocationSettings') ?? false;

  /// Checks without ever opening a permission sheet.
  static Future<bool> hasPrecisePermission() async =>
      await _channel.invokeMethod<bool>('hasPrecisePermission') ?? false;

  /// Opens the native permission sheet only after the user enables the switch.
  /// Approximate/reduced access is rejected because this feature promises a
  /// precise capture location.
  static Future<bool> requestPrecisePermission() async {
    return await _channel.invokeMethod<bool>('requestPrecisePermission') ??
        false;
  }
}

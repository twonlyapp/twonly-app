import 'package:flutter/services.dart';

/// Keeps screenshots and screen recordings from showing the app's content:
/// `FLAG_SECURE` on Android, a secure layer around the Flutter view on iOS.
abstract final class ScreenProtection {
  static const _channel = MethodChannel('eu.twonly/screen_protection');

  static Future<void> enable() => _channel.invokeMethod<void>('enable');

  static Future<void> disable() => _channel.invokeMethod<void>('disable');
}

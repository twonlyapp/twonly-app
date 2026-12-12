import 'package:flutter/services.dart';

/// The app's version and the device it runs on, as shown in the help pages
/// and attached to feedback.
class AppInfo {
  const AppInfo({
    required this.version,
    required this.packageName,
    required this.osVersion,
    required this.deviceModel,
  });

  static const _channel = MethodChannel('eu.twonly/app_info');
  static Future<AppInfo>? _loading;

  /// Like "0.8.4".
  final String version;
  final String packageName;

  /// Like "Android 15" or "iOS 18.2".
  final String osVersion;

  /// Like "Pixel 8 (google)" or "iPhone16,1".
  final String deviceModel;

  /// Fetched once; these values do not change while the app runs.
  /// A failed fetch is tried again on the next call.
  static Future<AppInfo> load() =>
      _loading ??= _fetch()
        ..then((_) {}, onError: (Object _) => _loading = null);

  static Future<AppInfo> _fetch() async {
    final info = await _channel.invokeMapMethod<String, String>('get');
    return AppInfo(
      version: info?['version'] ?? '',
      packageName: info?['packageName'] ?? '',
      osVersion: info?['osVersion'] ?? '',
      deviceModel: info?['deviceModel'] ?? '',
    );
  }
}

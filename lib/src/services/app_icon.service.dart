import 'package:flutter/services.dart';

/// The home screen icons to choose from. The names are the ones the native
/// side knows, and the colors match scripts/generate_app_icons.py.
enum AppIconColor {
  green(background: Color(0xFF57CC99), links: Color(0xFFFFFFFF)),
  dark(background: Color(0xFF082117), links: Color(0xFF32BE80)),
  white(background: Color(0xFFFFFFFF), links: Color(0xFF32BE80)),
  mint(background: Color(0xFFC0F0D2), links: Color(0xFF00522F));

  const AppIconColor({required this.background, required this.links});

  final Color background;
  final Color links;
}

/// The system remembers the chosen icon, so nothing is stored here.
abstract final class AppIconService {
  static const _channel = MethodChannel('eu.twonly/app_icon');

  static Future<AppIconColor> load() async {
    final name = await _channel.invokeMethod<String>('get');
    return AppIconColor.values.asNameMap()[name] ?? AppIconColor.green;
  }

  static Future<void> change(AppIconColor icon) =>
      _channel.invokeMethod<void>('set', {'icon': icon.name});
}

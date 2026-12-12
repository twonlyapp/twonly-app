import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:url_launcher/url_launcher.dart';

/// Hands a destination to the user's own navigation app.
///
/// twonly only passes coordinates. Routing, GPS positioning and offline maps
/// are the navigation app's job, so this needs no permission, API key or
/// network access. A navigation app with offline maps (Organic Maps, for
/// example) can route without a connection.
class NavigationService {
  const NavigationService._();

  /// Seven decimals are about one centimeter, more than any fix provides.
  static String _format(double latitude, double longitude) =>
      '${latitude.toStringAsFixed(7)},${longitude.toStringAsFixed(7)}';

  /// The links tried in order, for the given platform.
  ///
  /// - Android: `geo:` opens the system's preferred map app (Organic Maps,
  ///   Google Maps, OsmAnd, ...), or asks the user to choose one.
  /// - iOS: `geo-navigation:` opens the default navigation app the user chose
  ///   (iOS 18.4+ in the EU, iOS 26.2+ in Japan). Elsewhere no app handles
  ///   it, and the Apple Maps link is used instead.
  @visibleForTesting
  static List<Uri> candidates(
    double latitude,
    double longitude,
    TargetPlatform platform,
  ) {
    final coordinate = _format(latitude, longitude);
    return switch (platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => [
        Uri.parse('geo-navigation:///directions?destination=$coordinate'),
        Uri.parse('https://maps.apple.com/?daddr=$coordinate'),
      ],
      _ => [Uri.parse('geo:0,0?q=$coordinate')],
    };
  }

  /// Opens directions to the destination in an external app. Returns false
  /// if no installed app accepted it.
  static Future<bool> openNavigation(double latitude, double longitude) async {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      return false;
    }
    final uris = candidates(latitude, longitude, defaultTargetPlatform);
    for (final (index, uri) in uris.indexed) {
      final isLast = index == uris.length - 1;
      try {
        // Only a custom scheme can be unhandled. The final link is launched
        // without asking, as launching reports failure on its own.
        if (!isLast && !uri.isScheme('https') && !await canLaunchUrl(uri)) {
          continue;
        }
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } on PlatformException catch (error) {
        Log.warn('Could not open navigation app (${uri.scheme}): $error');
      }
    }
    return false;
  }
}

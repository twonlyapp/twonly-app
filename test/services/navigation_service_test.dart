import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/services/navigation.service.dart';

void main() {
  test('Android hands the destination to the preferred map app', () {
    expect(
      NavigationService.candidates(52.52, 13.405, TargetPlatform.android),
      [Uri.parse('geo:0,0?q=52.5200000,13.4050000')],
    );
  });

  test('iOS prefers the default navigation app, then Apple Maps', () {
    expect(
      NavigationService.candidates(-33.8688, 151.2093, TargetPlatform.iOS),
      [
        Uri.parse(
          'geo-navigation:///directions?destination=-33.8688000,151.2093000',
        ),
        Uri.parse('https://maps.apple.com/?daddr=-33.8688000,151.2093000'),
      ],
    );
  });

  test('invalid coordinates are never launched', () async {
    expect(await NavigationService.openNavigation(double.nan, 0), isFalse);
    expect(await NavigationService.openNavigation(91, 0), isFalse);
    expect(await NavigationService.openNavigation(0, 181), isFalse);
  });
}

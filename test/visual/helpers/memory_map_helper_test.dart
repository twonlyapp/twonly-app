import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:twonly/src/visual/helpers/memory_map.helper.dart';
import 'package:twonly/src/visual/helpers/memory_map_countries.helper.dart';

MemoryMapPoint point(
  double latitude,
  double longitude, [
  String id = 'photo',
]) => MemoryMapPoint(mediaId: id, latitude: latitude, longitude: longitude);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MemoryMapCountry> countries;
  setUpAll(() async => countries = await loadMemoryMapCountries());

  test('story routes connect each author from oldest to newest', () {
    MemoryMapPoint stop(int sender, double latitude, double longitude) =>
        MemoryMapPoint(
          mediaId: 'story',
          latitude: latitude,
          longitude: longitude,
          senderId: sender,
        );
    final features =
        (storyRouteGeoJson([
                  stop(1, 34, -118),
                  stop(2, 48, 11),
                  stop(1, 35, 139),
                  stop(1, 35, 139),
                  stop(1, 52, 13),
                  stop(2, 48, 11),
                ])['features']!
                as List)
            .cast<Map<String, Object>>();
    expect(features.map((f) => (f['geometry']! as Map)['coordinates']), [
      [
        [13, 52],
        [139, 35],
      ],
      // Across the Pacific, not back around the globe.
      [
        [139, 35],
        [242, 34],
      ],
    ]);
    expect(features.map((f) => (f['properties']! as Map)['age']), [0.5, 1]);
  });

  test('starts at the country with most photos across all its cities', () {
    final camera = mostPopulatedMemoryCamera(
      [
        point(48.8566, 2.3522),
        point(48.8567, 2.3523),
        point(52.52, 13.405),
        point(53.5511, 9.9937),
        point(48.1351, 11.582),
        point(double.nan, 13),
      ],
      countries: countries,
    );
    expect(camera.target.longitude, closeTo(10.437, 0.01));
    expect(camera.target.latitude, inInclusiveRange(50, 53));
    expect(camera.zoom, inInclusiveRange(3, 6));
  });

  test(
    'a single photo still frames its country and respects available space',
    () {
      final camera = mostPopulatedMemoryCamera(
        [point(52.52, 13.405)],
        countries: countries,
      );
      final smaller = mostPopulatedMemoryCamera(
        [point(52.52, 13.405)],
        countries: countries,
        width: 250,
        height: 200,
      );
      expect(camera.target.longitude, closeTo(10.437, 0.01));
      expect(camera.zoom, lessThan(6));
      expect(smaller.zoom, lessThan(camera.zoom));
    },
  );

  test('country lookup handles islands and enclaves', () {
    for (final (latitude, longitude, code) in [
      (52.52, 13.405, 'DEU'),
      (48.8566, 2.3522, 'FRA'),
      (40.7812, -73.9665, 'USA'),
      (1.3521, 103.8198, 'SGP'),
      (-17.8, 178.1, 'FJI'),
      (-29.31, 27.49, 'LSO'),
      (-25.75, 28.19, 'ZAF'),
    ]) {
      expect(
        countries
            .where((c) => c.contains(latitude, longitude))
            .map((c) => c.code),
        [code],
      );
    }
  });

  test('country framing wraps the date line', () {
    final camera = mostPopulatedMemoryCamera(
      [point(-17.8, 178.1)],
      countries: countries,
    );
    expect(camera.target.longitude.abs(), greaterThan(170));
    expect(camera.zoom, greaterThan(3));
    expect(camera.zoom.isFinite, isTrue);
  });

  test(
    'country ties prefer the first photo and sea locations have a fallback',
    () {
      final german = point(52.52, 13.405);
      final french = point(48.8566, 2.3522);
      final tied = mostPopulatedMemoryCamera([
        german,
        french,
      ], countries: countries);
      final onlyGerman = mostPopulatedMemoryCamera([
        german,
      ], countries: countries);
      expect(tied.target, onlyGerman.target);
      expect(tied.zoom, onlyGerman.zoom);
      final sea = mostPopulatedMemoryCamera([
        point(0, 0),
      ], countries: countries);
      expect(sea.target, const LatLng(0, 0));
      expect(sea.zoom, 14);
    },
  );

  test(
    'starts at the most populated area, rather than the worldwide center',
    () {
      final camera = mostPopulatedMemoryCamera([
        point(40.7, -74),
        point(51.5, -0.1),
        for (var i = 0; i < 20; i++) point(52.52 + i * 0.001, 13.405),
      ]);
      expect(camera.target.latitude, closeTo(52.5295, 0.001));
      expect(camera.target.longitude, closeTo(13.405, 0.001));
      expect(camera.zoom, greaterThan(10));
    },
  );

  test('adjacent cells and date line locations remain one neighborhood', () {
    final camera = mostPopulatedMemoryCamera([
      point(0, 179.99),
      point(0, -179.99),
      point(0.01, 180),
      point(52, 13),
    ]);
    expect(camera.target.longitude.abs(), closeTo(180, 0.01));
    expect(camera.target.latitude, closeTo(0.0033, 0.001));
  });

  test('single and colocated images have a useful capped initial zoom', () {
    for (final points in [
      [point(0, 0)],
      [point(0, 0), point(0, 0)],
    ]) {
      final camera = mostPopulatedMemoryCamera(points);
      expect(camera.target.latitude, closeTo(0, 0.000001));
      expect(camera.target.longitude, 0);
      expect(camera.zoom, 14);
    }
  });

  test(
    'initial camera ignores invalid coordinates and clamps polar projection',
    () {
      final camera = mostPopulatedMemoryCamera([
        point(double.nan, 10),
        point(52, double.infinity),
        point(91, 13),
        point(90, 0),
      ]);
      expect(camera.target.latitude, closeTo(85.05112878, 0.00001));
      expect(camera.zoom.isFinite, isTrue);
      expect(mostPopulatedMemoryCamera([]).zoom, 2);
    },
  );

  test(
    'viewport includes edge points and excludes out of bounds coordinates',
    () {
      bool contains(MemoryMapPoint p) => memoryMapContains(
        p,
        south: 50,
        north: 54,
        west: 10,
        east: 16,
      );
      expect(contains(point(52, 13)), isTrue);
      expect(contains(point(50, 10)), isTrue);
      expect(contains(point(54, 16)), isTrue);
      expect(contains(point(55, 13)), isFalse);
      expect(contains(point(52, 17)), isFalse);
      expect(contains(point(double.nan, 13)), isFalse);
    },
  );

  test('viewport handles the date line and repeated world copies', () {
    bool contains(double longitude, double west, double east) =>
        memoryMapContains(
          point(0, longitude),
          south: -10,
          north: 10,
          west: west,
          east: east,
        );
    expect(contains(179, 170, -170), isTrue);
    expect(contains(-179, 170, -170), isTrue);
    expect(contains(0, 170, -170), isFalse);
    expect(contains(-175, 170, 190), isTrue);
    expect(contains(10, -180, 180), isTrue);
    expect(contains(-179, 180, 540), isTrue);
  });

  test('GeoJSON preserves photo identity and uses longitude first', () {
    final json = memoryMapGeoJson([point(52, 13, 'berlin'), point(91, 13)]);
    final features = json['features']! as List;
    expect(features, hasLength(1));
    expect(features.single, {
      'type': 'Feature',
      'id': 'berlin',
      'properties': {'mediaId': 'berlin'},
      'geometry': {
        'type': 'Point',
        'coordinates': [13.0, 52.0],
      },
    });
  });
}

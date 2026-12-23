import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/helpers/map_style.helper.dart';

/// Same MapLibre renderer and map styles as Memories, with one current point
/// and an optional trail of earlier points.
class LocationMap extends StatefulWidget {
  const LocationMap({
    required this.latitude,
    required this.longitude,
    this.interactive = false,
    this.inline = false,
    this.initialCameraPosition,
    this.onCameraChanged,
    this.trail = const [],
    this.showMyLocation = false,
    this.followPoint = true,
    this.onUserGesture,
    this.onMapCreated,
    this.onMyLocation,
    super.key,
  });
  final double latitude;
  final double longitude;
  final bool interactive;
  final bool inline;
  final CameraPosition? initialCameraPosition;
  final ValueChanged<CameraPosition>? onCameraChanged;

  /// Earlier points, oldest first, drawn as a fading line to the current one.
  final List<LatLng> trail;

  /// Draws the device's own position and the direction the phone points.
  /// Needs location permission.
  final bool showMyLocation;

  /// Whether a new point moves the camera to it (fullscreen map only).
  final bool followPoint;

  /// The user touched the fullscreen map, for example to pan it.
  final VoidCallback? onUserGesture;
  final ValueChanged<MapLibreMapController>? onMapCreated;

  /// The device's own position, while [showMyLocation] is on.
  final ValueChanged<LatLng>? onMyLocation;

  /// Street names of the map styles appear from zoom 15.
  static const fullscreenZoom = 16.0;
  @override
  State<LocationMap> createState() => _LocationMapState();
}

class _LocationMapState extends State<LocationMap> {
  static const _pointSource = 'current-location';
  static const _pointLayer = 'current-location-marker';
  static const _trailSource = 'location-trail';
  static const _trailLineLayer = 'location-trail-line';
  static const _trailPointLayer = 'location-trail-points';
  static const _markerColor = '#337eae';

  MapLibreMapController? _map;
  Animation<double>? _routeAnimation;
  bool _closing = false;
  bool _markerReady = false;
  String? _style;
  bool _ready = false;
  bool _failed = false;
  int _generation = 0;
  Timer? _timeout;
  Future<void> _operations = Future.value();
  CameraPosition? _cameraPosition;
  LatLng get _point => LatLng(widget.latitude, widget.longitude);
  CameraPosition get _initialCamera =>
      _cameraPosition ??
      widget.initialCameraPosition ??
      CameraPosition(
        target: _point,
        zoom: widget.interactive && !widget.inline
            ? LocationMap.fullscreenZoom
            : 14,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (!identical(animation, _routeAnimation)) {
      _routeAnimation?.removeStatusListener(_handleRouteAnimation);
      _routeAnimation = animation;
      animation?.addStatusListener(_handleRouteAnimation);
      _closing = animation?.status == AnimationStatus.reverse;
    }
    final style = mapStyleForBrightness(Theme.of(context).brightness);
    if (style != _style) {
      _style = style;
      _map = null;
      _markerReady = false;
      _ready = false;
      _failed = false;
      _generation++;
      _startTimeout();
    }
  }

  // Like WebxdcAppView, pause native rendering before the first closing
  // frame. The route animation covers app-bar back, system back and gestures.
  void _handleRouteAnimation(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      setState(() => _closing = true);
      _timeout?.cancel();
      unawaited(_setMapPaused(true));
    } else if (status == AnimationStatus.forward ||
        (status == AnimationStatus.completed && _closing)) {
      setState(() => _closing = false);
      if (!_ready) _startTimeout();
      unawaited(_setMapPaused(false));
    }
  }

  Future<void> _setMapPaused(bool paused) async {
    final map = _map;
    final generation = _generation;
    if (map == null || map.isDisposed) return;
    try {
      if (paused) {
        await map.pauseMap();
      } else {
        await map.resumeMap();
        if (mounted && generation == _generation && !_closing && _ready) {
          _updatePoint();
        }
      }
    } catch (error) {
      if (mounted && generation == _generation && !map.isDisposed) {
        Log.error('Could not change location map rendering: $error');
      }
    }
  }

  void _startTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 20), () {
      if (mounted && !_ready) setState(() => _failed = true);
    });
  }

  @override
  void didUpdateWidget(covariant LocationMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.latitude != oldWidget.latitude ||
        widget.longitude != oldWidget.longitude ||
        !listEquals(widget.trail, oldWidget.trail) ||
        (widget.followPoint && !oldWidget.followPoint) ||
        (!widget.interactive &&
            widget.initialCameraPosition != oldWidget.initialCameraPosition)) {
      _cameraPosition = null;
      if (_ready) _updatePoint();
    }
  }

  Map<String, dynamic> _trailData() {
    final trail = widget.trail;
    return <String, dynamic>{
      'type': 'FeatureCollection',
      'features': [
        if (trail.isNotEmpty)
          {
            'type': 'Feature',
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                for (final point in [...trail, _point])
                  [point.longitude, point.latitude],
              ],
            },
            'properties': <String, dynamic>{},
          },
        for (final (index, point) in trail.indexed)
          {
            'type': 'Feature',
            'geometry': {
              'type': 'Point',
              'coordinates': [point.longitude, point.latitude],
            },
            // 0 is the oldest point, 1 the newest.
            'properties': {'age': (index + 1) / trail.length},
          },
      ],
    };
  }

  void _updatePoint() {
    final map = _map;
    final generation = _generation;
    if (map == null || _closing) return;
    _operations = _operations.then((_) async {
      if (!mounted || generation != _generation || map.isDisposed || _closing) {
        return;
      }
      try {
        final data = <String, dynamic>{
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'geometry': {
                'type': 'Point',
                'coordinates': [widget.longitude, widget.latitude],
              },
              'properties': <String, dynamic>{},
            },
          ],
        };
        if (!_markerReady) {
          // The trail goes below the current point's marker.
          await map.addGeoJsonSource(_trailSource, _trailData());
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          await map.addLineLayer(
            _trailSource,
            _trailLineLayer,
            const LineLayerProperties(
              lineColor: _markerColor,
              lineWidth: 4,
              lineOpacity: 0.5,
              lineCap: 'round',
              lineJoin: 'round',
            ),
            filter: [
              '==',
              ['geometry-type'],
              'LineString',
            ],
            enableInteraction: false,
          );
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          const opacity = [
            'interpolate',
            ['linear'],
            ['get', 'age'],
            0,
            0.3,
            1,
            0.85,
          ];
          await map.addCircleLayer(
            _trailSource,
            _trailPointLayer,
            const CircleLayerProperties(
              circleRadius: 5,
              circleColor: _markerColor,
              circleOpacity: opacity,
              circleStrokeColor: '#ffffff',
              circleStrokeWidth: 2,
              circleStrokeOpacity: opacity,
            ),
            filter: [
              '==',
              ['geometry-type'],
              'Point',
            ],
            enableInteraction: false,
          );
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          await map.addGeoJsonSource(_pointSource, data);
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          await map.addCircleLayer(
            _pointSource,
            _pointLayer,
            const CircleLayerProperties(
              circleRadius: 9,
              circleColor: _markerColor,
              circleStrokeColor: '#ffffff',
              circleStrokeWidth: 3,
            ),
            enableInteraction: false,
          );
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          _markerReady = true;
        } else {
          await map.setGeoJsonSource(_trailSource, _trailData());
          if (!mounted || generation != _generation || map.isDisposed) {
            return;
          }
          await map.setGeoJsonSource(_pointSource, data);
        }
        if (!mounted ||
            generation != _generation ||
            map.isDisposed ||
            _closing) {
          return;
        }
        if (widget.inline || widget.initialCameraPosition != null) {
          await map.moveCamera(CameraUpdate.newCameraPosition(_initialCamera));
        } else if (widget.followPoint) {
          await map.animateCamera(CameraUpdate.newLatLng(_point));
        }
      } on Object {
        if (mounted && generation == _generation) {
          setState(() => _failed = true);
        }
      }
    });
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_handleRouteAnimation);
    _generation++;
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    // Pausing only freezes the native surface. Remove inline previews from
    // painting during the chat's closing animation so that frame cannot linger
    // above the surrounding Flutter content. Keep their state for canceled pops.
    return Offstage(
      offstage: (!widget.interactive || widget.inline) && _closing,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerDown: widget.interactive && !widget.inline
                ? (_) => widget.onUserGesture?.call()
                : null,
            child: MapLibreMap(
              key: ValueKey(_generation),
              myLocationEnabled: widget.showMyLocation,
              onUserLocationUpdated: (location) {
                if (mounted && generation == _generation) {
                  widget.onMyLocation?.call(location.position);
                }
              },
              // A cone on the own dot shows where the phone points, from the
              // compass. Only together with the dot: on iOS the heading mode
              // would turn the dot on by itself.
              myLocationRenderMode: widget.showMyLocation
                  ? MyLocationRenderMode.compass
                  : MyLocationRenderMode.normal,
              styleString: _style!,
              initialCameraPosition: _initialCamera,
              trackCameraPosition: widget.interactive,
              onCameraMove: (position) {
                if (!mounted || generation != _generation || _closing) return;
                _cameraPosition = position;
                widget.onCameraChanged?.call(position);
              },
              onCameraIdle: () {
                if (!mounted || generation != _generation || _closing) return;
                final position = _map?.cameraPosition;
                if (position == null) return;
                _cameraPosition = position;
                widget.onCameraChanged?.call(position);
              },
              gestureRecognizers: widget.interactive && widget.inline
                  ? {
                      const Factory<OneSequenceGestureRecognizer>(
                        EagerGestureRecognizer.new,
                      ),
                    }
                  : null,
              // Initialize our marker inside _updatePoint's guarded operations.
              // Plugin annotation managers initialize before this widget's style
              // callback and can throw uncaught styleNotFound during teardown.
              annotationOrder: const [],
              scrollGesturesEnabled: widget.interactive,
              zoomGesturesEnabled: widget.interactive,
              minMaxZoomPreference: widget.inline
                  ? const MinMaxZoomPreference(0, 22)
                  : MinMaxZoomPreference.unbounded,
              rotateGesturesEnabled: widget.interactive && !widget.inline,
              tiltGesturesEnabled: false,
              // The fullscreen view keeps its controls at the bottom.
              attributionButtonPosition: widget.interactive && !widget.inline
                  ? AttributionButtonPosition.topRight
                  : AttributionButtonPosition.bottomRight,
              attributionButtonMargins: widget.interactive && !widget.inline
                  ? math.Point(16, MediaQuery.paddingOf(context).top + 16)
                  : null,
              onMapCreated: (map) {
                if (mounted && generation == _generation) {
                  _map = map;
                  widget.onMapCreated?.call(map);
                  if (_closing) unawaited(_setMapPaused(true));
                }
              },
              onStyleLoadedCallback: () {
                if (!mounted || generation != _generation) return;
                _timeout?.cancel();
                setState(() {
                  _ready = true;
                  _failed = false;
                });
                _updatePoint();
              },
            ),
          ),
          if (!_ready && !_failed)
            const Center(child: CircularProgressIndicator()),
          if (_failed)
            Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.lang.memoriesMapLoadError,
                        textAlign: TextAlign.center,
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _generation++;
                          _map = null;
                          _markerReady = false;
                          _ready = false;
                          _failed = false;
                          _startTimeout();
                        }),
                        child: Text(context.lang.manualVerificationRetry),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/log.dart';

/// One camera's live preview while both cameras run.
@immutable
class DualCameraStream {
  const DualCameraStream({
    required this.textureId,
    required this.width,
    required this.height,
    required this.quarterTurns,
    required this.mirror,
    this.minZoom = 1,
    this.maxZoom = 1,
  });

  factory DualCameraStream.fromMap(Map<Object?, Object?> map) {
    return DualCameraStream(
      textureId: map['textureId']! as int,
      width: (map['width']! as num).toDouble(),
      height: (map['height']! as num).toDouble(),
      quarterTurns: map['quarterTurns']! as int,
      mirror: map['mirror']! as bool,
      minZoom: (map['minZoom']! as num).toDouble(),
      maxZoom: (map['maxZoom']! as num).toDouble(),
    );
  }

  final int textureId;

  /// Size of the frames as the texture holds them.
  final double width;
  final double height;

  /// How far the frames have to be turned to stand upright in portrait.
  final int quarterTurns;

  /// Whether the upright frames still have to be mirrored, for the selfie.
  final bool mirror;

  /// How far this camera zooms. It starts at 1.
  final double minZoom;
  final double maxZoom;

  /// Size of the picture once it stands upright.
  Size get uprightSize =>
      quarterTurns.isOdd ? Size(height, width) : Size(width, height);

  /// The upright, unscaled preview, sized [uprightSize].
  Widget build() {
    Widget view = SizedBox(
      width: width,
      height: height,
      child: Texture(textureId: textureId),
    );
    if (quarterTurns % 4 != 0) {
      view = RotatedBox(quarterTurns: quarterTurns, child: view);
    }
    if (mirror) view = Transform.flip(flipX: true, child: view);
    return view;
  }
}

/// Both cameras' previews.
@immutable
class DualCameraPreview {
  const DualCameraPreview({required this.back, required this.front});

  final DualCameraStream back;
  final DualCameraStream front;
}

/// The back and the front camera running at the same time, for a photo from
/// each. Implemented natively (`NativeDualCamera.swift`,
/// `DualCameraChannel.kt`), because the camera plugin runs one camera at a
/// time. The camera plugin's controller has to be disposed before [start].
abstract final class DualCamera {
  static const _channel = MethodChannel('eu.twonly/dual_camera');

  static Future<bool>? _supported;

  /// Called when the running cameras stopped on their own.
  static void Function(String message)? onError;

  /// Whether this device can run both cameras at once. Asked once.
  static Future<bool> isSupported() {
    if (!Platform.isIOS && !Platform.isAndroid) return Future.value(false);
    return _supported ??= _channel
        .invokeMethod<bool>('isSupported')
        .then(
          (supported) => supported ?? false,
          onError: (Object error) {
            Log.warn('Could not check for dual camera support: $error');
            return false;
          },
        );
  }

  /// Starts both cameras. Throws a [PlatformException] when they cannot run.
  static Future<DualCameraPreview> start() async {
    _channel.setMethodCallHandler(_handleCall);
    final result = await _channel.invokeMapMethod<String, Object?>('start');
    if (result == null) {
      throw PlatformException(
        code: 'start_failed',
        message: 'The dual camera returned no preview.',
      );
    }
    return DualCameraPreview(
      back: DualCameraStream.fromMap(result['back']! as Map<Object?, Object?>),
      front: DualCameraStream.fromMap(
        result['front']! as Map<Object?, Object?>,
      ),
    );
  }

  /// Zooms one of the running cameras; the other keeps its zoom.
  static Future<void> setZoom({
    required bool front,
    required double level,
  }) async {
    try {
      await _channel.invokeMethod<void>('setZoom', {
        'front': front,
        'level': level,
      });
    } on PlatformException catch (error) {
      Log.warn('Could not zoom the dual camera: $error');
    }
  }

  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException catch (error) {
      Log.warn('Could not stop the dual camera: $error');
    }
  }

  static Future<void> _handleCall(MethodCall call) async {
    if (call.method == 'error') {
      onError?.call(call.arguments?.toString() ?? 'unknown');
    }
  }
}

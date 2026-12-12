import 'package:flutter/services.dart';

const _channel = MethodChannel('eu.twonly/app_restart');

/// Ends this process so the next start initializes from scratch.
///
/// Android relaunches the app right away. iOS does not allow an app to start
/// itself, so it exits and, if notifications are already allowed, leaves a
/// notification ([notificationTitle], [notificationBody]) to reopen it. It
/// never asks for the permission here: that prompt would appear in the middle
/// of an account reset.
///
/// Throws a [PlatformException] if the restart could not be started; on
/// success the process ends shortly after this returns.
Future<void> restartApp({
  required String notificationTitle,
  required String notificationBody,
}) => _channel.invokeMethod<void>('restart', {
  'notificationTitle': notificationTitle,
  'notificationBody': notificationBody,
});

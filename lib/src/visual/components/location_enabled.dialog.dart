import 'package:flutter/widgets.dart';
import 'package:twonly/src/services/location_metadata.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';

/// Returns whether device location is on. If it is off, explains that and
/// offers its settings; the caller retries once the user comes back.
Future<bool> ensureLocationEnabled(BuildContext context) async {
  if (await LocationMetadataService.isLocationEnabled()) return true;
  if (!context.mounted) return false;
  final lang = context.lang;
  final open = await showAlertDialog(
    context,
    lang.liveLocationDisabledTitle,
    lang.liveLocationDisabledBody,
    customOk: lang.liveLocationNotificationsSettings,
  );
  if (open) await LocationMetadataService.openLocationSettings();
  return false;
}

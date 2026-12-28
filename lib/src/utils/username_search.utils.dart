import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';

/// Whether others find the user by searching for their username.
bool get isUsernameDiscoverable =>
    !userService.currentUser.hiddenFromUsernameSearch;

/// Changes the setting on the server, which enforces it, and remembers it
/// only once the server confirmed. Returns whether that worked.
Future<bool> setUsernameDiscoverable(
  BuildContext context, {
  required bool discoverable,
}) async {
  try {
    await RustApi.setUsernameDiscoverable(discoverable: discoverable);
    await UserService.update((u) => u.hiddenFromUsernameSearch = !discoverable);
    return true;
  } catch (error) {
    Log.warn('Could not change the username search setting: $error');
    if (context.mounted) {
      showSnackbar(context, context.lang.errorInternalError);
    }
    return false;
  }
}

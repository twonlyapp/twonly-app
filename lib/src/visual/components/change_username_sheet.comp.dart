import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/text_input_sheet.comp.dart';
import 'package:twonly/src/visual/views/groups/group.view.dart';

/// Asks for a new username and changes it on the server. Returns whether the
/// user has a different username now.
Future<bool> changeUsername(BuildContext context) async {
  final username = await showTextInputSheet(
    context,
    leading: const AvatarIcon(myAvatar: true, fontSize: 32),
    title: context.lang.registerUsernameDecoration,
    confirmLabel: context.lang.save,
    initialText: userService.currentUser.username,
    hintText: context.lang.registerUsernameDecoration,
    inputFormatters: [
      LengthLimitingTextInputFormatter(12),
      FilteringTextInputFormatter.allow(RegExp('[a-z0-9A-Z._]')),
    ],
  );
  if (!context.mounted ||
      username == null ||
      username.isEmpty ||
      username == userService.currentUser.username) {
    return false;
  }

  final result = await rustApiResult(
    RustApi.changeUsername(username: username),
  );
  if (result.isError) {
    if (!context.mounted) return false;
    switch (result.error) {
      case ErrorCode.UsernameAlreadyTaken:
        showSnackbar(context, context.lang.errorUsernameAlreadyTaken);
      case ErrorCode.UsernameNotValid:
        showSnackbar(context, context.lang.errorUsernameNotValid);
      default:
        showNetworkIssue(context);
    }
    return false;
  }

  await UserService.update(
    (u) => u
      ..username = username
      ..avatarCounter = u.avatarCounter + 1,
  );
  return true;
}

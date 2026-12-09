import 'package:flutter/material.dart';
import 'package:twonly/src/utils/misc.dart';

Future<bool> showAlertDialog(
  BuildContext context,
  String title,
  String? content, {
  String? customOk,
  String? customCancel,
  bool scrollable = false,
}) async {
  final okText = customOk ?? context.lang.ok;
  final cancelText = customCancel ?? context.lang.cancel;

  return await showDialog<bool>(
        context: context,
        // The buttons pop with the dialog's own context: the caller's context
        // may be gone by the time a button is pressed.
        builder: (dialogContext) => AlertDialog(
          scrollable: scrollable,
          title: Text(title),
          content: (content == null) ? null : Text(content),
          actions: [
            TextButton(
              child: Text(cancelText),
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            TextButton(
              child: Text(okText),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ) ??
      false;
}

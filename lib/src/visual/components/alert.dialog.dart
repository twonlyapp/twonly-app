import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';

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

/// Asks to confirm an action that cannot be undone, such as deleting.
/// Resolves to `true` only when the user confirms.
Future<bool> showDestructiveConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          backgroundColor: dialogContext.color.surface,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    color: dialogContext.color.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: MyButton(
                        variant: MyButtonVariant.secondaryMiddle,
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: Text(dialogContext.lang.cancel),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: MyButton(
                        variant: MyButtonVariant.errorMiddle,
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        child: Text(confirmLabel),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ) ??
      false;
}

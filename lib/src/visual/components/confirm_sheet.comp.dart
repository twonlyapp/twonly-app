import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';

/// Asks to confirm an action in a bottom sheet. Resolves to `true` only when
/// the user confirms. [destructive] draws the confirm button in the error
/// color, for actions such as blocking or deleting.
Future<bool> showConfirmSheet(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? description,
  Widget? leading,
  bool destructive = false,
}) async {
  return await showModalBottomSheet<bool>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: context.color.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        clipBehavior: Clip.antiAlias,
        // The buttons pop with the sheet's own context: the caller's context
        // may be gone by the time a button is pressed.
        builder: (sheetContext) {
          final textTheme = Theme.of(sheetContext).textTheme;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[
                    leading,
                    const SizedBox(height: 12),
                  ],
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: sheetContext.color.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  OverflowBar(
                    alignment: MainAxisAlignment.center,
                    spacing: 12,
                    overflowSpacing: 8,
                    overflowAlignment: OverflowBarAlignment.center,
                    children: [
                      MyButton(
                        variant: MyButtonVariant.secondaryMiddle,
                        onPressed: () => Navigator.pop(sheetContext, false),
                        child: Text(sheetContext.lang.cancel),
                      ),
                      MyButton(
                        variant: destructive
                            ? MyButtonVariant.errorMiddle
                            : MyButtonVariant.primaryMiddle,
                        onPressed: () => Navigator.pop(sheetContext, true),
                        child: Text(confirmLabel),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ) ??
      false;
}

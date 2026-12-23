import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/svg_icon.element.dart';

/// Asks whether a twonly link came straight from its owner, which is what
/// allows marking the contact as verified.
class LinkTrustDialog extends StatelessWidget {
  const LinkTrustDialog({
    required this.title,
    required this.message,
    this.contact,
    super.key,
  });

  final String title;
  final String message;
  final Contact? contact;

  /// True only if the user confirmed that the link came from the person.
  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String message,
    Contact? contact,
  }) async {
    final trusted = await showDialog<bool>(
      context: context,
      builder: (_) => LinkTrustDialog(
        title: title,
        message: message,
        contact: contact,
      ),
    );
    return trusted ?? false;
  }

  @override
  Widget build(BuildContext context) {
    // Buttons pop with this dialog's own context: the caller's context may
    // already be gone, or belong to another navigator.
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      backgroundColor: context.color.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (contact != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AvatarIcon(contactId: contact!.userId, fontSize: 16),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      getContactDisplayName(contact!),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],
            const SvgIcon(assetPath: SvgIcons.verifiedGreen, size: 88),
            const SizedBox(height: 24),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                color: context.color.onSurface.withValues(alpha: 0.72),
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: MyButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(
                  context.lang.gotLinkFromFriend,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: MyButton(
                variant: MyButtonVariant.secondary,
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(context.lang.cancel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

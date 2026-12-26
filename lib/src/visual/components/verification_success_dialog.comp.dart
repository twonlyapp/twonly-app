import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/verification_success_animation.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/svg_icon.element.dart';

enum VerificationSuccessAction { close, openChat, scanAnother }

/// Shown when a contact's public key has been successfully verified. The
/// caller acts on the button the user picked.
class VerificationSuccessDialog extends StatelessWidget {
  const VerificationSuccessDialog({
    required this.contact,
    this.message,
    this.offerChat = false,
    this.offerScanAnother = false,
    super.key,
  });

  final Contact contact;

  /// Replaces the default text.
  final String? message;

  /// Offers to open the chat, which only exists for a connected contact.
  final bool offerChat;
  final bool offerScanAnother;

  static bool isConnected(Contact contact) =>
      contact.accepted && !contact.blocked;

  static Future<VerificationSuccessAction> show(
    BuildContext context,
    Contact contact, {
    String? message,
    bool offerChat = false,
    bool offerScanAnother = false,
  }) async {
    final action = await showDialog<VerificationSuccessAction>(
      context: context,
      barrierDismissible: false,
      builder: (_) => VerificationSuccessDialog(
        contact: contact,
        message: message,
        offerChat: offerChat,
        offerScanAnother: offerScanAnother,
      ),
    );
    return action ?? VerificationSuccessAction.close;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final textTheme = Theme.of(context).textTheme;
    final displayName = getContactDisplayName(contact);
    final connected = isConnected(contact);
    final showChat = offerChat && connected;

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
      ),
      clipBehavior: Clip.antiAlias,
      backgroundColor: colors.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            VerificationSuccessAnimation(
              child: _VerifiedAvatar(contactId: contact.userId),
            ),
            const SizedBox(height: 8),
            Text(
              displayName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              message ??
                  (connected
                      ? context.lang.verificationConnectedBody(displayName)
                      : context.lang.verifiedPublicKey(displayName)),
              textAlign: TextAlign.center,
              style: textTheme.bodyLarge?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 28),
            if (showChat) ...[
              SizedBox(
                width: double.infinity,
                child: _DialogButton(
                  action: VerificationSuccessAction.openChat,
                  variant: MyButtonVariant.primaryMiddle,
                  icon: MyIcons.chatBubble,
                  label: context.lang.verificationOpenChat,
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (offerScanAnother)
              Row(
                children: [
                  _DialogButton(
                    action: VerificationSuccessAction.close,
                    variant: MyButtonVariant.secondaryDense,
                    label: context.lang.close,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DialogButton(
                      action: VerificationSuccessAction.scanAnother,
                      variant: MyButtonVariant.secondaryDense,
                      label: context.lang.verificationScanAnother,
                    ),
                  ),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                child: _DialogButton(
                  action: VerificationSuccessAction.close,
                  variant: showChat
                      ? MyButtonVariant.secondaryDense
                      : MyButtonVariant.primaryMiddle,
                  label: context.lang.close,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.action,
    required this.variant,
    required this.label,
    this.icon,
  });

  final VerificationSuccessAction action;
  final MyButtonVariant variant;
  final String label;
  final MyIcons? icon;

  @override
  Widget build(BuildContext context) {
    return MyButton(
      variant: variant,
      onPressed: () => Navigator.pop(context, action),
      // Long translations shrink instead of wrapping in the shared row.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              MyIcon(icon!, size: 18),
              const SizedBox(width: 10),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

class _VerifiedAvatar extends StatelessWidget {
  const _VerifiedAvatar({required this.contactId});

  final int contactId;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.surface,
            border: Border.all(color: colors.primary, width: 3),
          ),
          child: ClipOval(
            child: AvatarIcon(contactId: contactId, fontSize: 48),
          ),
        ),
        PositionedDirectional(
          end: -2,
          bottom: -2,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surface,
            ),
            child: const SvgIcon(assetPath: SvgIcons.verifiedGreen, size: 30),
          ),
        ),
      ],
    );
  }
}

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/password_breach.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';

/// The backup password protects every key of the account and can be guessed
/// offline by whoever holds the backup. `backupPasswordRequirement` names it.
const minBackupPasswordLength = 10;

Future<bool> isSecurePassword(String password) async {
  final badPasswordsStr = await rootBundle.loadString(
    'assets/passwords/bad_passwords.txt',
  );
  final badPasswords = badPasswordsStr.split('\n');
  if (badPasswords.contains(password)) {
    return false;
  }
  // Check if the password meets all criteria
  return RegExp('[A-Z]').hasMatch(password) &&
      RegExp('[a-z]').hasMatch(password) &&
      RegExp('[0-9]').hasMatch(password);
}

/// Warns about a weak password, and about a leaked one when [checkBreaches] is
/// set. Resolves to `true` when the password should be used.
Future<bool> confirmBackupPassword(
  BuildContext context,
  String password, {
  required bool checkBreaches,
}) async {
  if (checkBreaches) {
    final result = await checkPasswordBreach(password);
    if (!context.mounted) return false;
    switch (result) {
      case PasswordBreachResult.breached:
        return await _showPasswordWarning(
          context,
          title: context.lang.backupPasswordBreached,
          description: context.lang.backupPasswordBreachedDesc,
        );
      case PasswordBreachResult.unavailable:
        if (!await _showPasswordWarning(
          context,
          title: context.lang.backupPasswordBreachCheckFailed,
          description: context.lang.backupPasswordBreachCheckFailedDesc,
          isUnsafe: false,
        )) {
          return false;
        }
      case PasswordBreachResult.notFound:
        break;
    }
  }

  if (await isSecurePassword(password)) return true;
  if (!context.mounted) return false;
  return await _showPasswordWarning(
    context,
    title: context.lang.backupInsecurePassword,
    description: context.lang.backupInsecurePasswordDesc,
  );
}

/// Resolves to `true` only when the user chooses to continue anyway.
/// [isUnsafe] adds a red warning icon and draws that button in red. It is
/// unset when nothing is known to be wrong with the password.
Future<bool> _showPasswordWarning(
  BuildContext context, {
  required String title,
  required String description,
  bool isUnsafe = true,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          backgroundColor: dialogContext.color.surface,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isUnsafe) ...[
                  Center(
                    child: MyIcon(
                      MyIcons.warningAmberRounded,
                      size: 48,
                      color: dialogContext.color.error,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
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
                  description,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    color: dialogContext.color.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(dialogContext.lang.backupInsecurePasswordCancel),
                ),
                const SizedBox(height: 8),
                MyButton(
                  variant: isUnsafe
                      ? MyButtonVariant.errorMiddle
                      : MyButtonVariant.secondaryMiddle,
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(dialogContext.lang.backupInsecurePasswordOk),
                ),
              ],
            ),
          ),
        ),
      ) ??
      false;
}

class PasswordBreachCheckbox extends StatelessWidget {
  const PasswordBreachCheckbox({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;

  /// Null disables the checkbox.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return CheckboxListTile.adaptive(
      value: value,
      onChanged: onChanged == null
          ? null
          : (checked) => onChanged!(checked ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      title: Text(
        context.lang.backupPasswordBreachCheck,
        style: const TextStyle(fontSize: 14),
      ),
      secondary: IconButton(
        onPressed: () => _showExplanation(
          context,
          context.lang.backupPasswordBreachCheck,
          context.lang.backupPasswordBreachCheckDesc,
        ),
        tooltip: context.lang.backupPasswordBreachCheckInfo,
        icon: const MyIcon(MyIcons.infoOutline, size: 18),
      ),
    );
  }
}

class BackupPasswordTextField extends StatefulWidget {
  const BackupPasswordTextField({
    required this.controller,
    required this.labelText,
    this.onChanged,
    this.obscureByDefault = true,
    super.key,
  });

  final TextEditingController controller;
  final String labelText;
  final ValueChanged<String>? onChanged;
  final bool obscureByDefault;

  @override
  State<BackupPasswordTextField> createState() =>
      _BackupPasswordTextFieldState();
}

class _BackupPasswordTextFieldState extends State<BackupPasswordTextField> {
  late bool _obscureText;

  @override
  void initState() {
    super.initState();
    _obscureText = widget.obscureByDefault;
  }

  @override
  Widget build(BuildContext context) {
    return MyInput(
      controller: widget.controller,
      onChanged: widget.onChanged,
      obscureText: _obscureText,
      hintText: widget.labelText,
      suffixIcon: IconButton(
        onPressed: () {
          setState(() {
            _obscureText = !_obscureText;
          });
        },
        icon: MyIcon(
          _obscureText ? MyIcons.eye : MyIcons.eyeOff,
          size: 16,
        ),
      ),
    );
  }
}

class PasswordRequirementText extends StatelessWidget {
  const PasswordRequirementText({
    required this.text,
    required this.showError,
    super.key,
  });

  final String text;
  final bool showError;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: showError ? context.color.error : Colors.transparent,
        ),
      ),
    );
  }
}

void showBackupExplanation(BuildContext context) => _showExplanation(
  context,
  context.lang.settingsBackup,
  context.lang.backupTwonlySafeLongDesc,
);

void _showExplanation(BuildContext context, String title, String description) {
  final backgroundColor = Theme.of(context).scaffoldBackgroundColor;
  final textColor = context.color.onSurface;
  final subtitleColor = context.color.onSurfaceVariant;

  showModalBottomSheet<void>(
    context: context,
    backgroundColor: backgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(28),
      ),
    ),
    isScrollControlled: true,
    builder: (context) {
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                    color: context.color.outlineVariant,
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Text(
                description,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.5,
                  color: subtitleColor,
                ),
              ),
              const SizedBox(height: 32),
              MyButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.lang.passwordlessRecoveryInfoGotIt),
              ),
            ],
          ),
        ),
      );
    },
  );
}

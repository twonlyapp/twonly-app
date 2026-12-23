import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/backup/progress.dart';
import 'package:twonly/core/bridge/wrapper/backup.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/backup.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_progress.comp.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_setup.comp.dart';

class SetupBackupView extends StatefulWidget {
  const SetupBackupView({
    this.callBack,
    super.key,
  });

  // in case a callback is defined the callback
  // is called instead of the Navigator.pop()
  final VoidCallback? callBack;

  @override
  State<SetupBackupView> createState() => _SetupBackupViewState();
}

class _SetupBackupViewState extends State<SetupBackupView> {
  bool _isLoading = false;
  bool _checkBreaches = true;
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _repeatedController = TextEditingController();
  StreamSubscription<BackupProgress>? _progressSub;
  BackupProgress? _progress;

  @override
  void initState() {
    super.initState();
    // A password change uploads the identity before it returns.
    _progressSub = RustBackupArchive.progress().listen((progress) {
      if (mounted) setState(() => _progress = progress);
    });
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _passwordController.dispose();
    _repeatedController.dispose();
    super.dispose();
  }

  Future<void> _updateBackupPassword() async {
    final password = _passwordController.text;
    setState(() => _isLoading = true);
    final confirmed = await confirmBackupPassword(
      context,
      password,
      checkBreaches: _checkBreaches,
    );
    if (!mounted) return;
    if (!confirmed) {
      setState(() => _isLoading = false);
      return;
    }

    final verified = await authenticateUser(
      context.lang.backupChangePasswordAuthReason,
    );
    if (!mounted) return;
    if (!verified) {
      setState(() => _isLoading = false);
      showSnackbar(
        context,
        context.lang.backupChangePasswordAuthFailed,
      );
      return;
    }

    try {
      await BackupService.updateBackupPassword(password);
    } catch (error, stackTrace) {
      Log.warn('Could not change the backup password.', error, stackTrace);
      if (!mounted) return;
      setState(() => _isLoading = false);
      showSnackbar(context, context.lang.backupChangePasswordFailed);
      return;
    }
    await UserService.update((u) => u.isBackupEnabled = true);

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });

    if (widget.callBack != null) {
      widget.callBack!();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.lang.settingsBackup),
          actions: [
            IconButton(
              onPressed: () => showBackupExplanation(context),
              icon: const MyIcon(MyIcons.infoOutline),
              iconSize: 18,
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsetsGeometry.symmetric(
            vertical: 40,
            horizontal: 40,
          ),
          child: ListView(
            children: [
              Text(
                context.lang.backupSelectStrongPassword,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 30),
              BackupPasswordTextField(
                controller: _passwordController,
                labelText: context.lang.password,
                onChanged: (value) => setState(() {}),
              ),
              PasswordRequirementText(
                text: context.lang.backupPasswordRequirement,
                showError:
                    _passwordController.text.length < minBackupPasswordLength &&
                    _passwordController.text.isNotEmpty,
              ),
              const SizedBox(height: 5),
              BackupPasswordTextField(
                controller: _repeatedController,
                labelText: context.lang.passwordRepeated,
                onChanged: (value) => setState(() {}),
              ),
              PasswordRequirementText(
                text: context.lang.passwordRepeatedNotEqual,
                showError:
                    _passwordController.text != _repeatedController.text &&
                    _repeatedController.text.isNotEmpty,
              ),
              const SizedBox(height: 5),
              PasswordBreachCheckbox(
                value: _checkBreaches,
                onChanged: _isLoading
                    ? null
                    : (value) => setState(() => _checkBreaches = value),
              ),
              const SizedBox(height: 10),
              Center(
                child: MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  onPressed:
                      (!_isLoading &&
                          (_passwordController.text ==
                                      _repeatedController.text &&
                                  _passwordController.text.length >=
                                      minBackupPasswordLength ||
                              !kReleaseMode))
                      ? _updateBackupPassword
                      : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isLoading)
                        const SizedBox(
                          height: 12,
                          width: 12,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 1,
                          ),
                        )
                      else
                        const MyIcon(MyIcons.lockClockRounded),
                      const SizedBox(width: 8),
                      Text(
                        userService.currentUser.isBackupEnabled
                            ? context.lang.backupChangePassword
                            : context.lang.backupEnableBackup,
                      ),
                    ],
                  ),
                ),
              ),
              if (_isLoading &&
                  _progress != null &&
                  _progress!.stage != BackupStage.idle) ...[
                const SizedBox(height: 20),
                BackupProgressComp(progress: _progress!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

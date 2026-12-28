import 'dart:math';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/recovery.dart' as rust_recovery;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/recovery/table.dart' as db_recovery;
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/backup/components/recovery_card.comp.dart';
import 'package:twonly/src/visual/views/settings/backup/components/recovery_options.comp.dart';
import 'package:twonly/src/visual/views/settings/backup/passwordless_recovery/setup.passwordless_recovery.view.dart';

enum BackupReminder {
  /// No recovery option at all: offers both.
  missingBackup,

  /// Only a password: offers trusted friends for a forgotten password.
  passwordlessRecovery,

  /// Trusted friends are set up, but too few of them are left to count on.
  moreTrustedFriends;

  /// Fewer verified friends cannot complete the trusted friends setup.
  static const int _minEligibleFriends = 4;

  /// Below this many trusted friends, the user is asked to select more.
  static const int _minTrustedFriends = 6;

  /// Friends needed on top of the threshold, as the setup requires as well.
  static const int _spareFriends = 2;

  static const int _inactiveAfterDays = 14;

  /// The reminder the user needs right now. Trusted friends are only
  /// suggested when there are enough verified friends to select.
  static Future<BackupReminder?> current() async {
    final user = userService.currentUser;
    if (user.currentSetupPage != null) return null;

    final recovery = user.passwordLessRecovery;
    if (recovery == null && !user.isBackupEnabled) return missingBackup;

    final eligible = await rust_recovery.recoveryContacts(
      selection: db_recovery.RecoveryContacts.eligible,
      transaction: currentDatabaseSession(),
    );
    if (recovery == null) {
      return eligible.length < _minEligibleFriends
          ? null
          : passwordlessRecovery;
    }

    // Without another friend to add, there is nothing the user could do.
    if (eligible.every((friend) => friend.recoveryIsTrustedFriend)) return null;

    final trusted = await rust_recovery.recoveryContacts(
      selection: db_recovery.RecoveryContacts.trusted,
      transaction: currentDatabaseSession(),
    );
    final usable = trusted.where((friend) => !_isInactive(friend)).length;
    final needed = max(_minTrustedFriends, recovery.threshold + _spareFriends);
    return usable < needed ? moreTrustedFriends : null;
  }

  /// A friend who never confirmed is still pending, not inactive: every
  /// change of the trusted friends clears the confirmations.
  static bool _isInactive(Contact friend) {
    final lastHeartbeat = friend.recoveryLastHeartbeat;
    return lastHeartbeat != null &&
        clock.now().difference(lastHeartbeat).inDays > _inactiveAfterDays;
  }
}

/// Reminds users once per app start until their account recovery is set up.
class BackupReminderPresenter {
  BackupReminderPresenter._();

  static bool _handledThisSession = false;

  /// Leaves the reminder for the next app start, e.g. because another sheet
  /// already took this one.
  static void skipThisSession() => _handledThisSession = true;

  /// Returns whether the reminder was shown.
  static Future<bool> showIfNeeded(BuildContext context) async {
    if (_handledThisSession ||
        userService.currentUser.currentSetupPage != null) {
      return false;
    }
    _handledThisSession = true;

    final reminder = await BackupReminder.current();
    if (reminder == null) return false;
    if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return false;
    }
    await showBackupReminderSheet(context, reminder);
    return true;
  }
}

Future<void> showBackupReminderSheet(
  BuildContext context,
  BackupReminder reminder,
) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.7,
      child: BackupReminderSheet(reminder: reminder),
    ),
  );
}

class BackupReminderSheet extends StatelessWidget {
  const BackupReminderSheet({required this.reminder, super.key});

  final BackupReminder reminder;

  Future<void> _closeIfDone(BuildContext context) async {
    final current = await BackupReminder.current();
    if (context.mounted && current != reminder) Navigator.pop(context);
  }

  Future<void> _selectMoreFriends(BuildContext context) async {
    await context.navPush(const PasswordLessRecoverySetup());
    if (context.mounted) await _closeIfDone(context);
  }

  @override
  Widget build(BuildContext context) {
    final isMissingBackup = reminder == BackupReminder.missingBackup;
    final accent = isMissingBackup
        ? context.color.error
        : context.color.primary;
    final (title, description) = switch (reminder) {
      BackupReminder.missingBackup => (
        context.lang.backupReminderTitle,
        context.lang.backupReminderDesc,
      ),
      BackupReminder.passwordlessRecovery => (
        context.lang.passwordlessRecoveryReminderTitle,
        context.lang.passwordlessRecoveryReminderDesc,
      ),
      BackupReminder.moreTrustedFriends => (
        context.lang.moreTrustedFriendsReminderTitle,
        context.lang.moreTrustedFriendsReminderDesc,
      ),
    };
    return Material(
      color: context.color.surface,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 42,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: context.color.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                children: [
                  Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: MyIcon(
                        MyIcons.shieldRounded,
                        size: 32,
                        color: accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.color.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (reminder == BackupReminder.moreTrustedFriends)
                    RecoveryCard(
                      icon: MyIcons.shieldHeart,
                      title: context.lang.passwordlessRecoveryModifyBtn,
                      subtitle: context.lang.backupRecoveryOptionAMicrocopy,
                      onTap: () => _selectMoreFriends(context),
                    )
                  else
                    RecoveryOptionsComp(
                      showPassword: isMissingBackup,
                      onReturn: () => _closeIfDone(context),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

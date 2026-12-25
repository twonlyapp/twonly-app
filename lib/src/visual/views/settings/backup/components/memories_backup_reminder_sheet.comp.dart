import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/prompt_sheet.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/backup/memories_backup_detail.view.dart';

/// Suggests the Memories Backup a single time to users who collected enough
/// memories without it.
class MemoriesBackupReminderPresenter {
  MemoriesBackupReminderPresenter._();

  static const int _minMemories = 10;

  static bool _handledThisSession = false;

  /// Leaves the reminder for the next app start, e.g. because another sheet
  /// already took this one.
  static void skipThisSession() => _handledThisSession = true;

  /// Returns whether the reminder was shown.
  static Future<bool> showIfNeeded(BuildContext context) async {
    if (_handledThisSession) return false;
    final user = userService.currentUser;
    if (user.currentSetupPage != null ||
        user.isCloudBackupEnabled ||
        user.hideMemoriesBackupReminder) {
      return false;
    }
    _handledThisSession = true;

    final List<db_mediafiles.MediaFile> memories;
    try {
      memories = await rust_mediafiles.listMediaFiles(
        input: const db_mediafiles.MediaQuery(
          filter: db_mediafiles.MediaFilter.stored,
        ),
        transaction: currentDatabaseSession(),
      );
    } catch (error, stackTrace) {
      Log.warn('Could not count memories.', error, stackTrace);
      return false;
    }
    if (memories.length < _minMemories) return false;
    if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return false;
    }
    // Shown once: however the sheet is closed, it does not come back.
    await UserService.update((u) => u.hideMemoriesBackupReminder = true);
    if (!context.mounted) return false;
    await showMemoriesBackupReminderSheet(context);
    return true;
  }
}

/// [isFreePlan] overrides the user's plan, e.g. to preview both variants.
Future<void> showMemoriesBackupReminderSheet(
  BuildContext context, {
  bool? isFreePlan,
}) {
  return showPromptSheet(
    context,
    MemoriesBackupReminderSheet(isFreePlan: isFreePlan),
  );
}

class MemoriesBackupReminderSheet extends StatelessWidget {
  const MemoriesBackupReminderSheet({this.isFreePlan, super.key});

  final bool? isFreePlan;

  Future<void> _enable(BuildContext context) async {
    await openMemoriesBackup(context);
    if (context.mounted) Navigator.pop(context);
  }

  void _openPlans(BuildContext context) {
    final router = GoRouter.of(context);
    Navigator.pop(context);
    unawaited(router.push(Routes.settingsSubscription));
  }

  Future<void> _hideForever(BuildContext context) async {
    await UserService.update((u) => u.hideMemoriesBackupReminder = true);
    if (context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isFreePlan =
        this.isFreePlan ??
        context.read<PurchasesProvider>().plan == SubscriptionPlan.Free;
    final accent = context.color.primary;
    return PromptSheet(
      illustration: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: MyIcon(MyIcons.cloudUploadRounded, size: 32, color: accent),
      ),
      title: context.lang.memoriesBackupReminderTitle,
      description: isFreePlan
          ? context.lang.settingsStorageNoCloudBackupCard
          : context.lang.memoriesBackupReminderDesc,
      primaryLabel: isFreePlan
          ? context.lang.memoriesBackupReminderSeePlans
          : context.lang.memoriesBackupReminderEnable,
      onPrimary: isFreePlan
          ? () => _openPlans(context)
          : () => _enable(context),
      secondaryLabel: context.lang.memoriesBackupReminderHide,
      onSecondary: () => _hideForever(context),
    );
  }
}

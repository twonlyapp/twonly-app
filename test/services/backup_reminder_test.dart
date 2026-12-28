import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/core/user_config.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/views/settings/backup/components/backup_reminder_sheet.comp.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

void main() {
  setUp(() async {
    await locator.reset();
    locator.registerSingleton<UserService>(UserService());
    await TestDatabase.create();
  });
  tearDown(locator.reset);

  void setUser({
    bool password = false,
    int? threshold,
    String? currentSetupPage,
  }) {
    userService.currentUser =
        testUserConfig(
            userId: 1,
            username: 'me',
            displayName: 'Me',
            subscriptionPlan: 'Free',
            currentSetupPage: currentSetupPage,
            appVersion: 192,
          )
          ..isBackupEnabled = password
          ..passwordLessRecovery = threshold == null
              ? null
              : PasswordlessRecoveryConfig(threshold: threshold);
  }

  var nextId = 2;
  Future<void> addFriends(
    int count, {
    bool trusted = false,
    int? heartbeatDaysAgo,
  }) async {
    final heartbeat = heartbeatDaysAgo == null
        ? null
        : DateTime.now()
                  .subtract(Duration(days: heartbeatDaysAgo))
                  .millisecondsSinceEpoch ~/
              1000;
    for (var i = 0; i < count; i++) {
      final id = nextId++;
      await testDatabase.customStatement(
        'INSERT INTO contacts(user_id, username, accepted, '
        'recovery_is_trusted_friend, recovery_last_heartbeat) '
        'VALUES (?, ?, 1, ?, ?)',
        [id, 'friend_$id', if (trusted) 1 else 0, heartbeat],
      );
      await testDatabase.customStatement(
        "INSERT INTO key_verifications(contact_id, type) VALUES (?, 'manual')",
        [id],
      );
    }
  }

  test('a missing backup is reminded without any friends', () async {
    setUser();
    expect(await BackupReminder.current(), BackupReminder.missingBackup);
  });

  test('no reminder during the setup', () async {
    setUser(currentSetupPage: 'profile');
    expect(await BackupReminder.current(), isNull);
  });

  test('trusted friends are suggested once they can be set up', () async {
    setUser(password: true);
    await addFriends(3);
    expect(await BackupReminder.current(), isNull);
    await addFriends(1);
    expect(await BackupReminder.current(), BackupReminder.passwordlessRecovery);
  });

  test('few trusted friends ask for more if there are others', () async {
    setUser(threshold: 2);
    await addFriends(4, trusted: true, heartbeatDaysAgo: 1);
    expect(await BackupReminder.current(), isNull);
    await addFriends(1);
    expect(await BackupReminder.current(), BackupReminder.moreTrustedFriends);
  });

  test('inactive trusted friends ask for more', () async {
    setUser(threshold: 2);
    await addFriends(5, trusted: true, heartbeatDaysAgo: 1);
    await addFriends(1, trusted: true, heartbeatDaysAgo: 14);
    await addFriends(1);
    expect(await BackupReminder.current(), isNull);
    await testDatabase.customStatement(
      'UPDATE contacts SET recovery_last_heartbeat = '
      'recovery_last_heartbeat - 172800',
    );
    expect(await BackupReminder.current(), BackupReminder.moreTrustedFriends);
  });

  test('a high threshold needs more trusted friends', () async {
    setUser(threshold: 6);
    await addFriends(7, trusted: true, heartbeatDaysAgo: 1);
    await addFriends(1);
    expect(await BackupReminder.current(), BackupReminder.moreTrustedFriends);
  });

  test('friends who have not confirmed yet are not inactive', () async {
    setUser(threshold: 2);
    await addFriends(6, trusted: true);
    await addFriends(1);
    expect(await BackupReminder.current(), isNull);
  });
}

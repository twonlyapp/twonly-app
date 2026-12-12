import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
// Use the plugin's platform interface to simulate native authentication results.
// ignore: depend_on_referenced_packages
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:twonly/src/utils/misc.dart';

void main() {
  // authenticateUser waits for the app lifecycle after a successful prompt.
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalAuthPlatform previousPlatform;
  late Level previousLogLevel;
  late StreamSubscription<LogRecord> subscription;
  late List<LogRecord> records;

  setUp(() {
    previousPlatform = LocalAuthPlatform.instance;
    previousLogLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    records = [];
    subscription = Logger.root.onRecord.listen(records.add);
  });

  tearDown(() async {
    LocalAuthPlatform.instance = previousPlatform;
    Logger.root.level = previousLogLevel;
    await subscription.cancel();
  });

  for (final code in [
    LocalAuthExceptionCode.userCanceled,
    LocalAuthExceptionCode.systemCanceled,
    LocalAuthExceptionCode.authInProgress,
  ]) {
    for (final force in [true, false]) {
      test(
        '${code.name} denies access without error logs (force: $force)',
        () async {
          LocalAuthPlatform.instance = _AuthPlatform(
            error: LocalAuthException(code: code),
          );

          expect(await authenticateUser('Reopen media', force: force), isFalse);
          expect(
            records.where((record) => record.level >= Level.WARNING),
            isEmpty,
          );
        },
      );
    }
  }

  test('unexpected authentication errors are still logged', () async {
    LocalAuthPlatform.instance = _AuthPlatform(
      error: const LocalAuthException(code: LocalAuthExceptionCode.deviceError),
    );

    expect(await authenticateUser('Reopen media'), isFalse);
    expect(records.single.level, Level.SHOUT);
    expect(records.single.message, contains('deviceError'));
  });

  test('overlapping actions cannot start or share an authentication', () async {
    final platform = _PendingAuthPlatform();
    LocalAuthPlatform.instance = platform;
    final first = authenticateUser('First action');
    expect(platform.calls, 1);
    expect(await authenticateUser('Second action'), isFalse);
    expect(platform.calls, 1);
    platform.pending.complete(true);
    expect(await first, isTrue);

    platform.pending = Completer<bool>();
    final next = authenticateUser('Next action');
    expect(platform.calls, 2);
    platform.pending.complete(false);
    expect(await next, isFalse);
    expect(records.where((r) => r.level >= Level.WARNING), isEmpty);
  });

  test(
    'optional authentication still allows devices without credentials',
    () async {
      LocalAuthPlatform.instance = _AuthPlatform(
        error: const LocalAuthException(
          code: LocalAuthExceptionCode.noCredentialsSet,
        ),
      );

      expect(await authenticateUser('Reopen media', force: false), isTrue);
      expect(await authenticateUser('Reopen media'), isFalse);
    },
  );
}

class _PendingAuthPlatform extends LocalAuthPlatform {
  Completer<bool> pending = Completer<bool>();
  int calls = 0;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) {
    calls++;
    return pending.future;
  }
}

class _AuthPlatform extends LocalAuthPlatform {
  _AuthPlatform({required this.error});

  final LocalAuthException error;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    throw error;
  }
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/services/home_widget.service.dart';

class _WidgetApi implements RustLibApi {
  Future<void> Function()? sync;
  Future<void> Function()? purge;

  @override
  Future<void> crateBridgeApiRustApiSyncWidgetPermissions() async {
    await sync?.call();
  }

  @override
  Future<void> crateBridgeApiRustApiPurgeWidgetMedia() async {
    await purge?.call();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('eu.twonly/runtime_storage');
  final api = _WidgetApi();
  final calls = <String>[];
  late bool previousBackground;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    previousBackground = AppState.isAppInBackground;
    AppState.isAppInBackground = false;
    api
      ..sync = null
      ..purge = null;
    calls.clear();
    HomeWidgetService.invalidate();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
  });

  tearDown(() {
    AppState.isAppInBackground = previousBackground;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  for (final message in [
    'attempted to acquire a connection on a closed pool',
    'retry when active',
    'error returned from database: (code: 9) interrupted',
  ]) {
    test(
      'in-flight cleanup tolerates $message and retries on resume',
      () async {
        final started = Completer<void>();
        final pending = Completer<void>();
        api.purge = () {
          started.complete();
          return pending.future;
        };

        unawaited(HomeWidgetService.pruneSupersededMedia());
        await started.future;
        pending.completeError(Exception(message));
        await Future<void>.delayed(Duration.zero);
        expect(calls, isNot(contains('reloadWidgets')));

        api.purge = null;
        await HomeWidgetService.pruneSupersededMedia();
        expect(
          calls.where((method) => method == 'reloadWidgets'),
          hasLength(1),
        );
      },
    );

    test('in-flight sync tolerates $message and succeeds on resume', () async {
      final started = Completer<void>();
      final pending = Completer<void>();
      api.sync = () {
        started.complete();
        return pending.future;
      };

      // Startup/resume callers do not await the sync. Closing the pool during
      // its bridge call must not escape as an unhandled root-zone exception.
      unawaited(HomeWidgetService.syncPermissions());
      await started.future;
      pending.completeError(Exception(message));
      await Future<void>.delayed(Duration.zero);
      expect(calls, isNot(contains('reloadWidgets')));

      api.sync = null;
      await HomeWidgetService.syncPermissions();
      expect(calls.where((method) => method == 'reloadWidgets'), hasLength(1));
    });
  }

  for (final (cleanup, code) in [(false, 5), (true, 5), (false, 517)]) {
    test(
      'a cancelled widget lock wait is retried on resume '
      '(cleanup: $cleanup, code: $code)',
      () async {
        final started = Completer<void>();
        final pending = Completer<void>();
        Future<void> run() => cleanup
            ? HomeWidgetService.pruneSupersededMedia()
            : HomeWidgetService.syncPermissions();
        Future<void> wait() {
          started.complete();
          return pending.future;
        }

        if (cleanup) {
          api.purge = wait;
        } else {
          api.sync = wait;
        }
        final running = run();
        await started.future;
        AppState.isAppInBackground = true;
        pending.completeError(
          Exception(
            'error returned from database: (code: $code) database is locked',
          ),
        );
        await running;
        expect(calls, isNot(contains('reloadWidgets')));
        AppState.isAppInBackground = false;
        api
          ..purge = null
          ..sync = null;
        await run();
        expect(
          calls.where((method) => method == 'reloadWidgets'),
          hasLength(1),
        );
      },
    );
  }

  test('widget lock failures in the foreground remain reportable', () async {
    final error = Exception('(code: 5) database is locked');
    api.sync = () async => throw error;
    await expectLater(
      HomeWidgetService.syncPermissions(),
      throwsA(same(error)),
    );
    api.purge = () async => throw error;
    await expectLater(
      HomeWidgetService.pruneSupersededMedia(),
      throwsA(same(error)),
    );
  });

  test('unexpected cleanup errors remain visible to the caller', () async {
    final error = StateError('widget database query failed');
    api.purge = () async => throw error;

    await expectLater(
      HomeWidgetService.pruneSupersededMedia(),
      throwsA(same(error)),
    );
    expect(calls, isNot(contains('reloadWidgets')));
  });

  test('unexpected sync errors remain visible to the caller', () async {
    final error = StateError('widget database query failed');
    api.sync = () async => throw error;

    await expectLater(
      HomeWidgetService.syncPermissions(),
      throwsA(same(error)),
    );
    expect(calls, isNot(contains('reloadWidgets')));
  });
}

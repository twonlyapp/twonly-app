import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/utils/log.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Completer<SentryEvent> captured;
  late bool previousErrorTracking;

  group('filterLogMessage', () {
    const token =
        'f91a8282e05d614aa0012a52534c9338086bd9e3f51a4c8ee33650a2ce1eb0f3';

    test('drops tokens from URL paths and keeps the rest', () {
      expect(
        Log.filterLogMessage(
          'ClientException: Connection reset, '
          'uri=https://api.twonly.eu/api/backup/archive/00000000075E6D5A/$token',
        ),
        'ClientException: Connection reset, '
        'uri=https://api.twonly.eu/api/backup/archive/00000000075E6D5A/<redacted>',
      );
    });

    test('drops query strings, which carry presigned signatures', () {
      expect(
        Log.filterLogMessage(
          'failed (https://s3.example.com/bucket/object?X-Amz-Signature=abc&X-Amz-Credential=def)',
        ),
        'failed (https://s3.example.com/bucket/object?<redacted>)',
      );
      expect(
        Log.filterLogMessage('see https://example.com?session=abc'),
        'see https://example.com?<redacted>',
      );
    });

    test('leaves URLs without secrets and other text alone', () {
      const plain =
          'Connection established uri=wss://api.twonly.eu/api/client attempt=1';
      expect(Log.filterLogMessage(plain), plain);
      expect(Log.filterLogMessage('no url here'), 'no url here');
    });

    test('still drops SQLite parameters', () {
      expect(
        Log.filterLogMessage(
          'SqliteException: constraint failed, parameters: secret, https://x.y/$token',
        ),
        'SqliteException: constraint failed, ',
      );
    });
  });

  test('log markers follow Flutter visibility', () async {
    final lines = <String>[];
    try {
      await runZoned(
        () async {
          Log.init();
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          Log.warn('visible log');
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          Log.warn('inactive app log');
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          Log.warn('background log');
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          Log.warn('resumed log');
          await Future<void>.delayed(Duration.zero);
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => lines.add(line),
        ),
      );
      expect(
        lines.singleWhere((line) => line.contains('visible log')),
        contains('[f]'),
      );
      expect(
        lines.singleWhere((line) => line.contains('inactive app log')),
        contains('[f]'),
      );
      expect(
        lines.singleWhere((line) => line.contains('background log')),
        contains('[b]'),
      );
      expect(
        lines.singleWhere((line) => line.contains('resumed log')),
        contains('[f]'),
      );
    } finally {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });

  setUp(() async {
    previousErrorTracking = AppState.allowErrorTrackingViaSentry;
    AppState.allowErrorTrackingViaSentry = true;
    captured = Completer<SentryEvent>();
    await Sentry.init((options) {
      options
        ..dsn = 'https://public@example.com/1'
        ..debug = false
        ..beforeSend = (event, hint) {
          captured.complete(event);
          // Inspect the real Sentry event without sending it over the network.
          return null;
        };
    });
  });

  tearDown(() async {
    AppState.allowErrorTrackingViaSentry = previousErrorTracking;
    await Sentry.close();
  });

  test('reports the upload cause and its original stack trace', () async {
    final error = TimeoutException('Upload timed out');
    final stackTrace = StackTrace.fromString(
      '#0      uploadArchive (package:twonly/upload.dart:42:7)',
    );

    Log.error(
      'Archive backup upload failed.',
      error: error,
      stackTrace: stackTrace,
    );

    final event = await captured.future;
    expect(event.throwable, same(error));
    final exception = event.exceptions!.single;
    expect(exception.type, 'TimeoutException');
    expect(exception.value, contains('Upload timed out'));
    expect(exception.stackTrace!.frames.single.function, 'uploadArchive');
    expect(event.contexts['log'], {'message': 'Archive backup upload failed.'});
  });

  test('operation diagnostics reach both the event and local log', () async {
    final error = StateError('camera initialization failed');
    final records = <String>[];
    final subscription = Logger.root.onRecord.listen(
      (record) => records.add(record.message),
    );
    try {
      Log.error(
        'Camera setup failed',
        error: error,
        diagnostics: {
          'stage': 'set_zoom',
          'elapsed_ms': 75,
          'initialized': true,
        },
      );
      final event = await captured.future;
      expect(event.throwable, same(error));
      expect(event.contexts['operation'], {
        'stage': 'set_zoom',
        'elapsed_ms': 75,
        'initialized': true,
      });
      expect(records.single, contains('stage: set_zoom'));
      expect(records.single, contains('elapsed_ms: 75'));
    } finally {
      await subscription.cancel();
    }
  });

  test('preserves exceptions passed as the log message', () async {
    final error = StateError('Backup unavailable');
    Log.error(error);

    final event = await captured.future;
    expect(event.throwable, same(error));
    expect(event.exceptions!.single.type, 'StateError');
  });

  test('camera transitions are retained as crash breadcrumbs', () async {
    Log.breadcrumb(
      'camera_setup_started',
      category: 'camera.lifecycle',
      data: {'lens': 'back'},
    );
    Log.error('Camera setup failed');
    final event = await captured.future;
    final crumb = event.breadcrumbs!.singleWhere(
      (b) => b.message == 'camera_setup_started',
    );
    expect(crumb.category, 'camera.lifecycle');
    expect(crumb.data, {'lens': 'back'});
  });

  test('message-only errors retain their message and caller stack', () async {
    Log.error('Archive backup upload failed with status 500.');

    final event = await captured.future;
    expect(
      event.exceptions!.single.value,
      'Exception: Archive backup upload failed with status 500.',
    );
    expect(event.exceptions!.single.stackTrace!.frames, isNotEmpty);
  });

  test('redacts SQLite parameters from the cause and log context', () async {
    final error = Exception(
      'SqliteException: write failed, parameters: [private message]',
    );
    Log.error('$error', error: error);

    final event = await captured.future;
    expect(event.exceptions!.single.value, isNot(contains('private message')));
    expect('${event.contexts['log']}', isNot(contains('private message')));
    expect(event.exceptions!.single.value, contains('write failed'));
  });

  test('does not report errors when tracking is disabled', () async {
    AppState.allowErrorTrackingViaSentry = false;
    Log.error(
      'Archive backup upload failed.',
      error: TimeoutException('Upload timed out'),
    );
    Log.error('Sentry only', onlyIfSentryEnabled: true);
    await Sentry.close();

    expect(captured.isCompleted, isFalse);
  });
}

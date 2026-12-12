import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/utils/mutex.dart';

void main() {
  test('sections run one at a time in call order', () async {
    final mutex = Mutex();
    final events = <String>[];
    final first = Completer<void>();

    final a = mutex.protect(() async {
      events.add('a start');
      await first.future;
      events.add('a end');
    });
    final b = mutex.protect(() async => events.add('b'));
    await Future<void>.delayed(Duration.zero);
    expect(events, ['a start']);

    first.complete();
    await Future.wait([a, b]);
    expect(events, ['a start', 'a end', 'b']);
  });

  test('a failing section passes its error on and releases the lock', () async {
    final mutex = Mutex();
    await expectLater(
      mutex.protect<void>(() => throw StateError('boom')),
      throwsStateError,
    );
    expect(await mutex.protect(() => 42), 42);
    expect(mutex.isLocked, isFalse);
  });

  test('isLocked covers running and waiting sections', () async {
    final mutex = Mutex();
    final release = Completer<void>();
    expect(mutex.isLocked, isFalse);

    final a = mutex.protect(() => release.future);
    final b = mutex.protect(() async {});
    expect(mutex.isLocked, isTrue);

    release.complete();
    await a;
    expect(mutex.isLocked, isTrue);
    await b;
    expect(mutex.isLocked, isFalse);
  });

  test(
    'a free mutex does not wait on the zone of an earlier section',
    () async {
      // Like a finished widget test: a zone whose microtasks no longer run.
      final mutex = Mutex();
      var zoneRuns = true;
      final zone = Zone.current.fork(
        specification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, task) {
            if (zoneRuns) parent.scheduleMicrotask(zone, task);
          },
        ),
      );
      await zone.run(() => mutex.protect(() async {}));
      // Let the finished section's future complete while its zone still runs.
      await Future<void>.delayed(Duration.zero);
      zoneRuns = false;

      expect(
        await mutex.protect(() => 1).timeout(const Duration(seconds: 1)),
        1,
      );
    },
  );
}

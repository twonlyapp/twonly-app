import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/utils/misc.dart';

void main() {
  testWidgets('returns at once while the app is resumed', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var done = false;
    unawaited(waitUntilAppResumed().then((_) => done = true));
    await tester.pump();
    expect(done, isTrue);
  });

  testWidgets('waits for the app to become active again', (tester) async {
    // The Face ID sheet makes the app inactive on iOS.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    var done = false;
    unawaited(waitUntilAppResumed().then((_) => done = true));
    await tester.pump(const Duration(seconds: 1));
    expect(done, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(done, isTrue);
  });

  testWidgets('gives up after the timeout', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    var done = false;
    unawaited(waitUntilAppResumed().then((_) => done = true));
    await tester.pump(const Duration(seconds: 2));
    expect(done, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(done, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}

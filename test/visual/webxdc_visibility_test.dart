import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/services/webxdc/webxdc_host.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/typing_indicator.dart';
import 'package:twonly/src/visual/views/webxdc/webxdc_app.view.dart';
import 'package:twonly/src/visual/views/webxdc/webxdc_presence.comp.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

class _WebxdcApi extends NativeTestApi {
  final visibleInstances = <String?>[];

  /// What the other members were told: the app that is open, or null once it
  /// was closed.
  final announced = <String?>[];

  @override
  Future<void> crateBridgeApiRustApiSendWebxdcOpen({
    required String groupId,
    required String instanceId,
  }) async => announced.add(instanceId);

  @override
  Future<void> crateBridgeApiRustApiSendChatClosed({
    required String groupId,
  }) async => announced.add(null);

  @override
  void crateBridgeWebxdcSetVisibleInstance({String? instanceId}) {
    visibleInstances.add(instanceId);
  }

  @override
  Future<void> crateBridgeWebxdcCacheUpdate({
    required String instanceId,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _WebxdcApi();
  final platformCalls = <MethodCall>[];
  final hcppCalls = <MethodCall>[];
  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  setUp(() async {
    api.visibleInstances.clear();
    api.announced.clear();
    platformCalls.clear();
    hcppCalls.clear();
    WebxdcHost.hybridComposition = false;
    await locator.reset();
    await TestDatabase.create();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 1,
      username: 'me',
      displayName: 'Me',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 180,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform_views,
          (call) async {
            platformCalls.add(call);
            if (call.method == 'create') return 0;
            if (call.method == 'resize') {
              final arguments = call.arguments as Map<Object?, Object?>;
              return {
                'width': arguments['width'],
                'height': arguments['height'],
              };
            }
            return null;
          },
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.platform_views_2,
          (call) async {
            hcppCalls.add(call);
            return null;
          },
        );
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views_2, null);
    WebxdcHost.hybridComposition = false;

    await locator.reset();
  });

  for (final hcpp in [false, true]) {
    testWidgets(
      'Android ${hcpp ? 'HCPP' : 'texture'} forwards page taps after the opening transition has settled',
      (tester) async {
        WebxdcHost.hybridComposition = hcpp;
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: const Scaffold(body: Text('Chat')),
          ),
        );
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const WebxdcAppView(
              launch: WebxdcLaunch(
                instanceId: 'game',
                groupId: 'chat',
                appId: 'game',
                origin: 'origin',
                title: 'Game',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surface = find.byType(AndroidViewSurface);
        await tester.tap(surface);
        await tester.pump();

        final calls = hcpp ? hcppCalls : platformCalls;
        final touches = calls
            .where((call) => call.method == 'touch')
            .map((call) => call.arguments as List<Object?>)
            .toList();
        expect(touches, hasLength(2));
        expect(touches.map((event) => event[3]), [0, 1]); // Down, up.
        final create = calls.singleWhere(
          (call) => call.method == 'create',
        );
        final parameters = create.arguments as Map<Object?, Object?>;
        expect(touches.every((event) => event[0] == parameters['id']), isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'reopening a game while its last screen is closing keeps the new one bound',
    (tester) async {
      WebxdcHost.initialize();
      const codec = StandardMethodCodec();
      Future<String> callBridge() async {
        final reply = Completer<ByteData?>();
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'eu.twonly/webxdc',
          codec.encodeMethodCall(
            const MethodCall('bridge', {
              'instanceId': 'game',
              'message': '{"id":1,"method":"noSuchMethod"}',
            }),
          ),
          reply.complete,
        );
        return codec.decodeEnvelope((await reply.future)!) as String;
      }

      Route<void> gameRoute() => MaterialPageRoute(
        builder: (_) => const WebxdcAppView(
          launch: WebxdcLaunch(
            instanceId: 'game',
            groupId: 'chat',
            appId: 'game',
            origin: 'origin',
            title: 'Game',
          ),
        ),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Chat')),
        ),
      );
      navigator.currentState!.push(gameRoute());
      await tester.pumpAndSettle();

      // Closed, and opened again before the closing animation is over: the
      // old screen is disposed only after the new one has attached.
      navigator.currentState!.pop();
      await tester.pump();
      navigator.currentState!.push(gameRoute());
      await tester.pumpAndSettle();

      expect(api.visibleInstances.last, 'game');
      expect(await callBridge(), contains('unknown method'));

      await tester.pumpWidget(const SizedBox.shrink());
      expect(api.visibleInstances.last, isNull);
      expect(await callBridge(), contains('this app is not open'));
    },
  );

  for (final appId in ['backend-uploaded-game', 'expenses']) {
    testWidgets(
      '$appId: only the foreground app route suppresses its alerts',
      (
        tester,
      ) async {
        final navigator = GlobalKey<NavigatorState>();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: WebxdcAppView(
              launch: WebxdcLaunch(
                instanceId: '$appId-chat-a',
                groupId: 'chat',
                appId: appId,
                origin: 'origin',
                title: appId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(api.visibleInstances.last, '$appId-chat-a');

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        expect(api.visibleInstances.last, isNull);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(api.visibleInstances.last, isNull);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(api.visibleInstances.last, '$appId-chat-a');

        final covered = navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Share')),
          ),
        );
        await tester.pumpAndSettle();
        expect(api.visibleInstances.last, isNull);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await covered;
        expect(api.visibleInstances.last, '$appId-chat-a');

        await tester.pumpWidget(const SizedBox.shrink());
        expect(api.visibleInstances.last, isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  const launch = WebxdcLaunch(
    instanceId: 'game',
    groupId: 'chat',
    appId: 'game',
    origin: 'origin',
    title: 'Game',
  );

  testWidgets('the chat is told for as long as the app is on screen', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Chat')),
      ),
    );
    navigator.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const WebxdcAppView(launch: launch)),
    );
    await tester.pumpAndSettle();
    expect(api.announced, ['game']);

    await tester.pump(chatOpenPingInterval);
    expect(api.announced, ['game', 'game']);

    // In the background it says so once, and is silent from then on.
    api.announced.clear();
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pump(chatOpenPingInterval * 3);
    expect(api.announced, [null]);

    api.announced.clear();
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    expect(api.announced, ['game']);

    api.announced.clear();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.pump(chatOpenPingInterval * 3);
    expect(api.announced, [null]);
  });

  testWidgets('with typing indicators off nothing is sent or shown', (
    tester,
  ) async {
    userService.currentUser.typingIndicators = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      const MaterialApp(home: WebxdcAppView(launch: launch)),
    );
    await tester.pump(chatOpenPingInterval * 2);
    expect(find.byType(WebxdcPresence), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(api.announced, isEmpty);
  });
}

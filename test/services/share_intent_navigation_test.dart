import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/intent/share_intent.service.dart';

/// Stands in for the home view, counting how often it is created.
class _Home extends StatefulWidget {
  const _Home(this.label);
  final String label;

  static int created = 0;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  @override
  void initState() {
    super.initState();
    _Home.created++;
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}

void main() {
  late GlobalKey<NavigatorState> navigatorKey;
  late GoRouter router;

  Future<void> pumpRouter(WidgetTester tester, String initialLocation) async {
    _Home.created = 0;
    navigatorKey = GlobalKey<NavigatorState>();
    router = GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: initialLocation,
      routes: [
        GoRoute(path: '/', builder: (_, _) => const _Home('home')),
        GoRoute(
          path: '/chats',
          builder: (_, _) => const _Home('chats home'),
          routes: [
            GoRoute(
              path: 'messages/:id',
              builder: (_, _) => const Text('messages'),
            ),
          ],
        ),
        GoRoute(path: '/settings', builder: (_, _) => const Text('settings')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  void pushScreen(String label) {
    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => Text(label)),
    );
  }

  testWidgets('closes screens, sheets and dialogs above the home view', (
    tester,
  ) async {
    await pumpRouter(tester, '/');
    unawaited(router.push('/settings'));
    await tester.pumpAndSettle();
    pushScreen('editor');
    await tester.pumpAndSettle();
    unawaited(
      showModalBottomSheet<void>(
        context: navigatorKey.currentContext!,
        builder: (_) => const Text('sheet'),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: navigatorKey.currentContext!,
        builder: (_) => const Text('dialog'),
      ),
    );
    await tester.pumpAndSettle();

    bringHomeToFront(navigatorKey.currentState!, router);
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('settings'), findsNothing);
    expect(find.text('editor'), findsNothing);
    expect(find.text('sheet'), findsNothing);
    expect(find.text('dialog'), findsNothing);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
    // The home view kept its state, so a screen lock is not shown again.
    expect(_Home.created, 1);
  });

  testWidgets('keeps the chats home view when a chat is open', (tester) async {
    await pumpRouter(tester, '/chats/messages/42');
    pushScreen('contact');
    await tester.pumpAndSettle();

    bringHomeToFront(navigatorKey.currentState!, router);
    await tester.pumpAndSettle();

    expect(find.text('chats home'), findsOneWidget);
    expect(find.text('messages'), findsNothing);
    expect(find.text('contact'), findsNothing);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/chats');
    expect(_Home.created, 1);
  });

  testWidgets('goes home when the first route has no home view', (
    tester,
  ) async {
    await pumpRouter(tester, '/settings');
    pushScreen('details');
    await tester.pumpAndSettle();

    bringHomeToFront(navigatorKey.currentState!, router);
    await tester.pumpAndSettle();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('settings'), findsNothing);
    expect(find.text('details'), findsNothing);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/providers/purchases.provider.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/memories/components/memory_thumbnail.comp.dart';
import 'package:twonly/src/visual/views/memories/components/selection_menu.comp.dart';
import 'package:twonly/src/visual/views/memories/memories.view.dart';

import '../../helpers/icon_finder.dart';
import '../../helpers/native_database.dart';
import '../../mocks/user_config.dart';

class _MemoriesApi extends NativeTestApi {
  final cloudDeletes = <String>[];
  Exception? cloudError;

  @override
  Future<void> crateBridgeApiRustApiDeleteMemory({
    required String mediaId,
  }) async {
    cloudDeletes.add(mediaId);
    if (cloudError != null) throw cloudError!;
  }

  @override
  Future<void> crateBridgeApiRustApiRemoveMediaFiles({
    required String mediaId,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PurchasesProvider extends ChangeNotifier
    with DiagnosticableTreeMixin
    implements PurchasesProvider {
  @override
  SubscriptionPlan get plan => SubscriptionPlan.Free;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The memories as the home view shows them: the selection's actions in a
/// bar at the bottom while one is open.
class _MemoriesHarness extends StatefulWidget {
  const _MemoriesHarness();

  @override
  State<_MemoriesHarness> createState() => _MemoriesHarnessState();
}

class _MemoriesHarnessState extends State<_MemoriesHarness> {
  final ValueNotifier<MemoriesSelection?> _selection = ValueNotifier(null);

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: MemoriesView(selection: _selection),
      bottomNavigationBar: ValueListenableBuilder<MemoriesSelection?>(
        valueListenable: _selection,
        builder: (context, selection, _) => selection == null
            ? const SizedBox.shrink()
            : MemoriesSelectionBar(selection: selection),
      ),
    );
  }
}

void main() {
  final api = _MemoriesApi();
  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  late TestDatabase database;
  late Directory support;
  late _PurchasesProvider purchases;

  setUp(() async {
    api
      ..cloudDeletes.clear()
      ..cloudError = null;
    database = await TestDatabase.create();
    locator.registerSingleton<UserService>(UserService());
    userService.currentUser = testUserConfig(
      userId: 1,
      username: 'test',
      displayName: 'Test',
      subscriptionPlan: 'Free',
      currentSetupPage: null,
      appVersion: 1,
    )..hideMemoriesBackupPromo = true;
    purchases = _PurchasesProvider();
    support = Directory.systemTemp.createTempSync('memories-selection-test-');
    AppEnvironment.initTesting(customSupportDir: support.path);
    await database.customStatement(
      "INSERT INTO media_files(media_id, type, stored, has_thumbnail) VALUES('first', 'image', 1, 1), ('second', 'image', 1, 1)",
    );
    for (final file in await watchRustDatabase(
      (control) => rust_mediafiles
          .watchMediaFiles(
            input: const db_mediafiles.MediaQuery(
              filter: db_mediafiles.MediaFilter.stored,
            ),
            control: control,
          )
          .map(orderedMediaFiles),
    ).first) {
      MediaFileService(file).thumbnailPath.writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
    }
  });

  /// Waits until the gallery shows both memories. The database answers on
  /// real time, and the gallery spaces its recomputes at least 250 ms apart
  /// on the test's fake clock, so both have to move on.
  Future<void> showGallery(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      if (find.byType(MemoriesThumbnailComp).evaluate().length == 2) break;
    }
    await tester.pumpAndSettle();
  }

  tearDown(() async {
    await locator.unregister<UserService>();

    purchases.dispose();
    support.deleteSync(recursive: true);
  });

  for (final cloudFailure in [false, true]) {
    testWidgets(
      cloudFailure
          ? 'failed cloud deletion is shown and keeps the memory selected'
          : 'missing local image can be deleted from the memories grid',
      (tester) async {
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        });
        if (cloudFailure) {
          await tester.runAsync(
            () => rust_mediafiles.updateMediaFiles(
              id: 'first',
              patch: MediaFilePatch(cloudState: CloudState.uploaded.name),
              transaction: currentDatabaseSession(),
            ),
          );
          api.cloudError = Exception('API error code 500');
        } else {
          // A request for a nonexistent cloud row would fail in the old path.
          api.cloudError = Exception('API error code 0');
        }
        await tester.pumpWidget(
          ChangeNotifierProvider<PurchasesProvider>.value(
            value: purchases,
            child: MaterialApp(
              theme: lightTheme,
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const _MemoriesHarness(),
            ),
          ),
        );
        // Let the gallery's database subscription replace its process cache.
        await showGallery(tester);
        final target = find.byWidgetPredicate(
          (widget) =>
              widget is MemoriesThumbnailComp &&
              widget.galleryItem.mediaService.mediaFile.mediaId == 'first',
        );
        expect(target, findsOneWidget);
        if (cloudFailure) {
          expect(
            tester
                .widget<MemoriesThumbnailComp>(target)
                .galleryItem
                .mediaService
                .mediaFile
                .cloudState
                .name,
            'uploaded',
          );
        }
        await tester.longPress(target);
        await tester.pumpAndSettle();
        await tester.tap(findMyIcon(MyIcons.deleteOutline));
        await tester.pumpAndSettle();
        expect(find.text('Are you sure?'), findsOneWidget);
        await tester.tap(
          find.ancestor(
            of: find.text(cloudFailure ? 'Completely' : 'Delete'),
            matching: find.byType(MyButton),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 350)),
        );
        await tester.pumpAndSettle();

        if (cloudFailure) {
          expect(api.cloudDeletes, ['first']);
          expect(target, findsOneWidget);
          expect(
            tester.widget<MemoriesThumbnailComp>(target).isSelected,
            isTrue,
          );
          expect(find.textContaining('API error code 500'), findsOneWidget);
        } else {
          await pumpNative(tester, until: () => target.evaluate().isEmpty);
          expect(api.cloudDeletes, isEmpty);
          expect(target, findsNothing);
          expect(
            await tester.runAsync(
              () => rust_mediafiles.getMediaFile(
                id: 'first',
                transaction: currentDatabaseSession(),
              ),
            ),
            isNull,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  for (final isRoot in [true, false]) {
    testWidgets(
      'back clears all selected memories on ${isRoot ? 'root' : 'pushed'} route',
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          ChangeNotifierProvider<PurchasesProvider>.value(
            value: purchases,
            child: MaterialApp(
              theme: lightTheme,
              navigatorKey: navigator,
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: isRoot
                  ? const _MemoriesHarness()
                  : const Scaffold(body: Text('Previous screen')),
            ),
          ),
        );
        if (!isRoot) {
          navigator.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => const _MemoriesHarness()),
          );
        }
        await showGallery(tester);

        final thumbnails = find.byType(MemoriesThumbnailComp);
        expect(thumbnails, findsNWidgets(2));
        await tester.longPress(thumbnails.first);
        await tester.pumpAndSettle();
        await tester.tap(thumbnails.last);
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<MemoriesThumbnailComp>(thumbnails)
              .every((thumbnail) => thumbnail.isSelected),
          isTrue,
        );

        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(MemoriesView), findsOneWidget);
        expect(
          tester
              .widgetList<MemoriesThumbnailComp>(thumbnails)
              .every(
                (thumbnail) =>
                    !thumbnail.isSelected && !thumbnail.selectionMode,
              ),
          isTrue,
        );

        expect(await navigator.currentState!.maybePop(), !isRoot);
        await tester.pumpAndSettle();
        if (!isRoot) {
          expect(find.text('Previous screen'), findsOneWidget);
          expect(find.byType(MemoriesView), findsNothing);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'dragging after a long press selects every memory passed, and the '
    'selection bar ends it',
    (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<PurchasesProvider>.value(
          value: purchases,
          child: MaterialApp(
            theme: lightTheme,
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const _MemoriesHarness(),
          ),
        ),
      );
      await showGallery(tester);

      final thumbnails = find.byType(MemoriesThumbnailComp);
      expect(thumbnails, findsNWidgets(2));
      expect(find.byType(MemoriesSelectionBar), findsNothing);

      final gesture = await tester.startGesture(
        tester.getCenter(thumbnails.first),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.moveTo(tester.getCenter(thumbnails.last));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        tester
            .widgetList<MemoriesThumbnailComp>(thumbnails)
            .every((thumbnail) => thumbnail.isSelected),
        isTrue,
      );
      expect(find.byType(MemoriesSelectionBar), findsOneWidget);

      await tester.tap(findMyIcon(MyIcons.arrowBack));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MemoriesThumbnailComp>(thumbnails)
            .every((thumbnail) => !thumbnail.isSelected),
        isTrue,
      );
      expect(find.byType(MemoriesSelectionBar), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(seconds: 1));
    },
  );
}

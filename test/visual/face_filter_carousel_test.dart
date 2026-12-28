import 'dart:ui' show GestureSettings;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/face_filter.service.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/face_filter_carousel.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/face_filter_hint.dart';

void main() {
  late List<FaceFilterType> selected;
  late PageController pages;
  late FaceFilterCarouselController controller;
  var photos = 0;

  Future<void> pumpRow(
    WidgetTester tester, {
    bool recording = false,
    bool enabled = true,
    ValueChanged<DragUpdateDetails>? onZoom,
  }) async {
    // Phones report a shorter distance than Flutter's own 18 pixels, and the
    // home view's pages go by it.
    tester.view.gestureSettings = GestureSettings(
      physicalTouchSlop: 8 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetGestureSettings);
    controller = FaceFilterCarouselController();
    selected = [];
    photos = 0;
    pages = PageController(initialPage: 1);
    addTearDown(pages.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Stack(
          children: [
            // The home view's pages lie below the camera controls.
            PageView(
              controller: pages,
              children: [for (var i = 0; i < 3; i++) Container()],
            ),
            // Like the camera view, whose vertical swipes zoom.
            GestureDetector(
              onVerticalDragUpdate: onZoom ?? (_) {},
              child: Stack(
                children: [
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: FaceFilterSwipeArea(
                      controller: controller,
                      enabled: enabled,
                      child: FaceFilterCarousel(
                        controller: controller,
                        selected: FaceFilterType.none,
                        onSelected: selected.add,
                        isVideoRecording: recording,
                        leading: const SizedBox(
                          key: Key('memories'),
                          height: 50,
                        ),
                        shutter: GestureDetector(
                          onTap: () => photos++,
                          child: Container(
                            key: const Key('shutter'),
                            width: 100,
                            height: 100,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(width: 7),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('a swipe left selects the next filter and moves the memories '
      'button along', (tester) async {
    await pumpRow(tester);
    final memories = find.byKey(const Key('memories'));
    final before = tester.getCenter(memories).dx;

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('shutter'))),
    );
    await gesture.moveBy(const Offset(-25, 0));
    await gesture.moveBy(const Offset(-25, 0));
    await tester.pump();
    expect(tester.getCenter(memories).dx, lessThan(before - 20));

    await gesture.moveBy(const Offset(-40, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(selected, [FaceFilterType.dog]);
    expect(tester.getCenter(memories).dx, closeTo(before - 88, 0.5));
    expect(
      tester.getCenter(find.bySemanticsLabel('Dog')),
      tester.getCenter(find.byKey(const Key('shutter'))),
    );
    expect(pages.page, 1);

    // The filter in the ring does not cover the shutter.
    await tester.tap(find.byKey(const Key('shutter')));
    expect(photos, 1);
  });

  testWidgets('a swipe right without a filter goes to the pages below', (
    tester,
  ) async {
    await pumpRow(tester);
    final row = tester.getRect(find.byType(FaceFilterCarousel));
    await tester.flingFrom(
      Offset(row.left + 40, row.center.dy),
      const Offset(300, 0),
      1500,
    );
    await tester.pumpAndSettle();

    expect(pages.page, 0);
    expect(selected, isEmpty);
  });

  testWidgets('swiping back removes the filter', (tester) async {
    await pumpRow(tester);
    final shutter = tester.getCenter(find.byKey(const Key('shutter')));
    await tester.timedDragFrom(
      shutter,
      const Offset(-90, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    await tester.timedDragFrom(
      shutter,
      const Offset(90, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();

    expect(selected.first, FaceFilterType.dog);
    expect(selected.last, FaceFilterType.none);
    expect(pages.page, 1);
  });

  testWidgets('the filter stays put during a recording', (tester) async {
    await pumpRow(tester, recording: true);
    await tester.drag(
      find.byKey(const Key('shutter')),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();

    expect(selected, isEmpty);
  });

  testWidgets('swipes from the edges of the row change the filter', (
    tester,
  ) async {
    await pumpRow(tester);
    final row = tester.getRect(find.byType(FaceFilterCarousel));

    await tester.timedDragFrom(
      Offset(row.right - 2, row.center.dy),
      const Offset(-90, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(selected.last, FaceFilterType.dog);

    await tester.timedDragFrom(
      Offset(row.left + 2, row.center.dy),
      const Offset(90, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(selected.last, FaceFilterType.none);
    expect(pages.page, 1);

    // Without a filter the same swipe goes to the chats.
    await tester.flingFrom(
      Offset(row.left + 2, row.center.dy),
      const Offset(400, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(pages.page, 0);
  });

  testWidgets('swipes above the row switch the pages, with and without a '
      'filter', (tester) async {
    await pumpRow(tester);
    final row = tester.getRect(find.byType(FaceFilterCarousel));
    final above = Offset(row.center.dx, row.top - 10);

    await tester.flingFrom(above, const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(pages.page, 2);
    expect(selected, isEmpty);

    pages.jumpToPage(1);
    await tester.tap(find.bySemanticsLabel('Dog'));
    await tester.pumpAndSettle();
    expect(selected, [FaceFilterType.dog]);

    await tester.flingFrom(above, const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect(pages.page, 0);
    expect(selected, [FaceFilterType.dog]);
  });

  testWidgets('a fast swipe on the shutter changes the filter both ways', (
    tester,
  ) async {
    await pumpRow(tester);
    final shutter = tester.getCenter(find.byKey(const Key('shutter')));
    for (final distance in [-30.0, 30.0]) {
      // So fast that one event is longer than any distance for a swipe.
      final gesture = await tester.startGesture(shutter);
      for (var i = 1; i <= 3; i++) {
        await gesture.moveBy(
          Offset(distance, 0),
          timeStamp: Duration(milliseconds: 16 * i),
        );
      }
      await gesture.up(timeStamp: const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      final hasFilter = selected.last != FaceFilterType.none;
      expect(hasFilter, distance < 0);
      expect(pages.page, 1);
    }
  });

  testWidgets('a flick of a single event changes the filter', (tester) async {
    await pumpRow(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('shutter'))),
    );
    await gesture.moveBy(const Offset(-90, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected.last, FaceFilterType.dog);
  });

  testWidgets('swiping on past the last filter takes it off', (tester) async {
    await pumpRow(tester);
    final shutter = tester.getCenter(find.byKey(const Key('shutter')));
    final memories = find.byKey(const Key('memories'));
    final before = tester.getCenter(memories).dx;
    Future<void> swipe(double distance) async {
      await tester.timedDragFrom(
        shutter,
        Offset(distance, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
    }

    // However far, one swipe to the last filter stops there.
    await swipe(-90.0 * FaceFilterType.values.length);
    expect(selected.last, FaceFilterType.values.last);

    // A little is not meant.
    await swipe(-12);
    expect(selected.last, FaceFilterType.values.last);

    final count = selected.length;
    await swipe(-90);
    // Without selecting the filters the row runs past.
    expect(selected.skip(count), [FaceFilterType.none]);
    expect(tester.getCenter(memories).dx, closeTo(before, 0.5));
    expect(pages.page, 1);

    await swipe(-90);
    expect(selected.last, FaceFilterType.dog);
  });

  testWidgets('going back takes the filter off', (tester) async {
    await pumpRow(tester);
    await tester.tap(find.bySemanticsLabel('Big eyes'));
    await tester.pumpAndSettle();
    expect(selected.last, FaceFilterType.bigEyes);

    final count = selected.length;
    controller.turnOff();
    await tester.pumpAndSettle();
    expect(selected.skip(count), [FaceFilterType.none]);
  });

  testWidgets('swiping up still zooms, and two fingers change no filter', (
    tester,
  ) async {
    var zoomed = 0.0;
    void onZoom(DragUpdateDetails details) => zoomed += details.delta.dy;
    await pumpRow(tester, onZoom: onZoom);
    // On the row, as only there the test has something to touch.
    final shutter = tester.getCenter(find.byKey(const Key('shutter')));
    await tester.timedDragFrom(
      shutter,
      const Offset(4, -150),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(zoomed, lessThan(-50));
    expect(selected, isEmpty);

    await pumpRow(tester, enabled: false);
    await tester.dragFrom(shutter, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
  });

  testWidgets('the face swap asks for the missing person', (tester) async {
    addTearDown(() {
      FaceFilterService.selected.value = FaceFilterType.none;
      FaceFilterService.people.value = 0;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('de'),
        home: const Center(child: FaceFilterHint()),
      ),
    );
    double shown() => tester
        .widget<FadeTransition>(
          find.descendant(
            of: find.byType(FaceFilterHint),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;

    FaceFilterService.selected.value = FaceFilterType.dog;
    await tester.pumpAndSettle();
    expect(shown(), 0);

    FaceFilterService.selected.value = FaceFilterType.faceSwap;
    FaceFilterService.people.value = 1;
    await tester.pumpAndSettle();
    expect(shown(), 1);
    expect(find.text('Es fehlt noch eine Person'), findsOneWidget);

    FaceFilterService.people.value = 2;
    await tester.pumpAndSettle();
    expect(shown(), 0);
  });

  testWidgets('the rainbow asks for an open mouth for a moment', (
    tester,
  ) async {
    addTearDown(() => FaceFilterService.selected.value = FaceFilterType.none);
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('de'),
        home: const Center(child: FaceFilterHint()),
      ),
    );
    double shown() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

    FaceFilterService.selected.value = FaceFilterType.rainbow;
    await tester.pump();
    expect(shown(), 1);
    expect(find.text('Öffne deinen Mund'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    expect(shown(), 0);

    // Another filter takes it away at once.
    FaceFilterService.selected.value = FaceFilterType.dog;
    await tester.pump();
    FaceFilterService.selected.value = FaceFilterType.rainbow;
    await tester.pump();
    expect(shown(), 1);
    FaceFilterService.selected.value = FaceFilterType.dog;
    await tester.pump();
    expect(shown(), 0);
  });

  testWidgets('every filter has a preview', (tester) async {
    for (final filter in FaceFilterType.values.skip(1)) {
      await rootBundle.load(filter.previewAsset!);
    }
  });
}

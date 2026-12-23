import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// Exercise the plugin boundary without opening a native picker.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

class _Picker extends ImagePickerPlatform {
  Completer<List<XFile>> pending = Completer<List<XFile>>();
  int calls = 0;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) {
    calls++;
    return pending.future;
  }

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => (await getMedia(
    options: const MediaOptions(allowMultiple: false),
  )).firstOrNull;
}

void main() {
  late ImagePickerPlatform previousPicker;
  late _Picker picker;

  setUpAll(initializeNativeDatabase);
  tearDownAll(RustLib.dispose);
  setUp(() async {
    AppEnvironment.initTesting();
    await TestDatabase.create();
    await locator.reset();
    locator.registerSingleton<UserService>(
      UserService()
        ..currentUser = testUserConfig(
          userId: 1,
          username: 'me',
          displayName: 'Me',
          subscriptionPlan: 'Free',
          currentSetupPage: null,
          appVersion: 227,
        ),
    );
    previousPicker = ImagePickerPlatform.instance;
    picker = _Picker();
    ImagePickerPlatform.instance = picker;
  });
  tearDown(() async {
    ImagePickerPlatform.instance = previousPicker;
    await locator.reset();
  });

  for (final allowVideos in [true, false]) {
    testWidgets('gallery taps are serialized (videos: $allowVideos)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MemoriesPickerView(title: 'Pick', allowVideos: allowVideos),
        ),
      );
      await pumpNative(tester);
      final button = find.widgetWithText(MyButton, 'Pick from gallery');
      // Capture the callback to also cover taps queued before the button rebuilds.
      final tap = tester.widget<MyButton>(button).onPressed!;
      tap();
      tap();
      expect(picker.calls, 1);
      picker.pending.complete([]);
      await pumpNative(tester);
      picker.pending = Completer<List<XFile>>();
      tap();
      expect(picker.calls, 2);
      picker.pending.completeError(PlatformException(code: 'already_active'));
      await pumpNative(tester);
      expect(tester.takeException(), isNull);
      picker.pending = Completer<List<XFile>>();
      tap();
      expect(picker.calls, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      picker.pending.complete([]);
      await pumpNative(tester);
      expect(tester.takeException(), isNull);
    });
  }
}

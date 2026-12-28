import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/visual/components/profile_qr_code.comp.dart';
import 'package:twonly/src/visual/themes/light.dart';

import '../helpers/native_database.dart';
import '../mocks/user_config.dart';

class _Api extends NativeTestApi {
  int codes = 0;

  @override
  Future<Uint8List> crateBridgeWrapperSignalRustSignalGetUserPublicKey() async {
    codes++;
    return Uint8List(33);
  }
}

void main() {
  final api = _Api();
  setUpAll(() => initializeNativeDatabase(api: api));
  tearDownAll(RustLib.dispose);
  tearDown(locator.reset);

  testWidgets('an open QR code is replaced every four minutes', (tester) async {
    await runNative(tester, () async {
      await TestDatabase.create();
      await locator.reset();
      locator.registerSingleton<UserService>(UserService());
      userService.currentUser = testUserConfig(
        userId: 42,
        username: 'me',
        displayName: 'Me',
        subscriptionPlan: 'Free',
        currentSetupPage: null,
        appVersion: 192,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: const ProfileQrCodeComp(showAvatar: false),
      ),
    );
    await pumpNative(
      tester,
      until: () => find.byType(QrImageView).evaluate().isNotEmpty,
    );
    expect(api.codes, 1);
    final first = tester.widget<QrImageView>(find.byType(QrImageView));

    await tester.pump(const Duration(minutes: 3, seconds: 50));
    expect(api.codes, 1);

    await tester.pump(const Duration(seconds: 10));
    await pumpNative(
      tester,
      until: () => !identical(
        tester.widget<QrImageView>(find.byType(QrImageView)),
        first,
      ),
    );
    expect(api.codes, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
    expect(api.codes, 2);
  });
}

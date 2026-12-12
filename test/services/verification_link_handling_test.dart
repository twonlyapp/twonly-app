import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/services/intent/share_intent.service.dart';
import 'package:twonly/src/utils/qr.utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('invalid QR profile links return a visible failure status', () async {
    final result = await QrCodeUtils.handleQrCodeLink(
      '${QrCodeUtils.linkPrefix}not-a-valid-profile',
    );

    expect(result.status, QrCodeLinkStatus.invalid);
    expect(result.profile, isNull);
    expect(result.contact, isNull);
  });

  test('shared twonly links reach the common URL handler as links', () {
    expect(
      pickIncomingShare([
        SharedFile(
          value: 'https://me.twonly.eu/alice#public-key',
          type: SharedMediaType.URL,
        ),
      ]),
      IncomingLink(Uri.parse('https://me.twonly.eu/alice#public-key')),
    );
  });
}

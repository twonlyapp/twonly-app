import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/qr.utils.dart';
import 'package:twonly/src/visual/components/contact_request_badge.comp.dart';
import 'package:twonly/src/visual/components/profile_qr_code.comp.dart';
import 'package:twonly/src/visual/components/share_profile_sheet.comp.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class PublicProfileView extends StatelessWidget {
  const PublicProfileView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: const [
          ContactRequestBadgeComp(),
          SizedBox(width: 15),
        ],
      ),
      body: ListView(
        children: [
          Container(width: double.infinity),
          const SizedBox(height: 10),
          const ProfileQrCodeComp(),
          const SizedBox(height: 20),
          Text(
            userService.currentUser.username,
            style: const TextStyle(fontSize: 24),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 20),
          BetterListTile(
            icon: MyIcons.qrCodeScannerRounded,
            text: context.lang.scanOtherProfile,
            onTap: () => context.push(
              Routes.cameraQRScanner,
              extra: {
                'openToVerify': true,
              },
            ),
          ),
          BetterListTile(
            icon: MyIcons.iosShareRounded,
            text: context.lang.shareYourProfile,
            subtitle: Text(
              QrCodeUtils.usernameLink(userService.currentUser.username),
            ),
            onTap: () => showShareProfileSheet(context),
          ),
        ],
      ),
    );
  }
}

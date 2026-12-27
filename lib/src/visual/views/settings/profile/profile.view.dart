import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/share_profile_sheet.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/text_input_sheet.comp.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/groups/group.view.dart';
import 'package:twonly/src/visual/views/settings/components/settings_layout.dart';
import 'package:twonly/src/visual/views/settings/profile/own_story_strip.comp.dart';

class ProfileView extends StatefulWidget {
  const ProfileView({super.key});

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  int twonlyScore = 0;
  late StreamSubscription<int> twonlyScoreSub;

  @override
  void initState() {
    super.initState();
    twonlyScoreSub =
        watchRustDatabase(
          (control) => rust_groups.watchGroupsTotalMedia(control: control),
        ).listen((
          update,
        ) {
          setState(() {
            twonlyScore = update;
          });
        });
  }

  @override
  void dispose() {
    twonlyScoreSub.cancel();
    super.dispose();
  }

  Future<void> updateUserDisplayName(String displayName) async {
    await UserService.update(
      (u) => u
        ..displayName = displayName
        ..avatarCounter = u.avatarCounter + 1,
    );
  }

  Future<void> _updateUsername(String username) async {
    var filteredUsername = username.replaceAll(
      RegExp('[^a-zA-Z0-9._]'),
      '',
    );

    if (filteredUsername.length > 12) {
      filteredUsername = filteredUsername.substring(0, 12);
    }

    final result = await rustApiResult(
      RustApi.changeUsername(username: filteredUsername),
    );
    if (result.isError) {
      if (!mounted) return;

      if (result.error == ErrorCode.UsernameAlreadyTaken ||
          result.error == ErrorCode.UsernameNotValid) {
        showSnackbar(
          context,
          result.error == ErrorCode.UsernameAlreadyTaken
              ? context.lang.errorUsernameAlreadyTaken
              : context.lang.errorUsernameNotValid,
        );
        return;
      }

      showNetworkIssue(context);

      return;
    }

    await UserService.update(
      (u) => u
        ..username = username
        ..avatarCounter = u.avatarCounter + 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsProfile),
      ),
      body: StreamBuilder<void>(
        stream: userService.onUserUpdated,
        builder: (context, _) {
          return SettingsList(
            children: <Widget>[
              const SizedBox(height: 25),
              const AvatarIcon(
                fontSize: 70,
                myAvatar: true,
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  MyButton(
                    variant: MyButtonVariant.secondaryDense,
                    onPressed: () async {
                      await context.push(Routes.settingsProfileModifyAvatar);
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const MyIcon(MyIcons.edit, size: 16),
                        const SizedBox(width: 8),
                        Text(context.lang.settingsProfileCustomizeAvatar),
                      ],
                    ),
                  ),
                  MyButton(
                    variant: MyButtonVariant.primaryDense,
                    onPressed: () => showShareProfileSheet(
                      context,
                      twonlyScore: twonlyScore,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const MyIcon(MyIcons.iosShareRounded, size: 16),
                        const SizedBox(width: 8),
                        Text(context.lang.shareYourProfile),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const OwnStoryStrip(),
              const SettingsDivider(),
              BetterListTile(
                icon: MyIcons.qrCodeScannerRounded,
                onTap: () => context.push(Routes.settingsPublicProfile),
                text: context.lang.profileYourQrCode,
              ),
              BetterListTile(
                icon: MyIcons.alternateEmail,
                text: context.lang.registerUsernameDecoration,
                subtitle: Text(userService.currentUser.username),
                onTap: () async {
                  final username = await showTextInputSheet(
                    context,
                    leading: const AvatarIcon(myAvatar: true, fontSize: 32),
                    title: context.lang.registerUsernameDecoration,
                    confirmLabel: context.lang.save,
                    initialText: userService.currentUser.username,
                    hintText: context.lang.registerUsernameDecoration,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(12),
                      FilteringTextInputFormatter.allow(
                        RegExp('[a-z0-9A-Z._]'),
                      ),
                    ],
                  );
                  if (context.mounted && username != null && username != '') {
                    await _updateUsername(username);
                  }
                },
              ),
              BetterListTile(
                icon: MyIcons.personEdit,
                text: context.lang.settingsProfileEditDisplayName,
                subtitle: Text(userService.currentUser.displayName),
                onTap: () async {
                  final displayName = await showTextInputSheet(
                    context,
                    leading: const AvatarIcon(myAvatar: true, fontSize: 32),
                    title: context.lang.settingsProfileEditDisplayName,
                    confirmLabel: context.lang.save,
                    initialText: userService.currentUser.displayName,
                    hintText: context.lang.settingsProfileEditDisplayNameNew,
                    inputFormatters: [LengthLimitingTextInputFormatter(30)],
                    textCapitalization: TextCapitalization.words,
                  );
                  if (context.mounted &&
                      displayName != null &&
                      displayName != '') {
                    await updateUserDisplayName(displayName);
                  }
                },
              ),
              BetterListTile(
                text: context.lang.yourTwonlyScore,
                icon: MyIcons.trophy,
                trailing: Text(
                  twonlyScore.toString(),
                  style: TextStyle(
                    color: context.color.primary,
                    fontSize: 18,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

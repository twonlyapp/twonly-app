import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/components/settings_layout.dart';

class SettingsMainView extends StatelessWidget {
  const SettingsMainView({super.key});

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;

    void open(String location) => context.push<void>(location);

    Widget category(
      MyIcons icon,
      String title,
      String route, {
      double iconSize = 20,
    }) {
      return BetterListTile(
        icon: icon,
        iconSize: iconSize,
        text: title,
        onTap: () => open(route),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(lang.settingsTitle)),
      body: SafeArea(
        top: false,
        child: StreamBuilder<void>(
          stream: userService.onUserUpdated,
          builder: (context, _) {
            final user = userService.currentUser;
            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                InkWell(
                  onTap: () => open(Routes.settingsProfile),
                  child: Padding(
                    padding: const EdgeInsets.all(30),
                    child: Row(
                      children: [
                        const AvatarIcon(
                          myAvatar: true,
                          fontSize: 30,
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                user.displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 20,
                                ),
                              ),
                              Text(
                                user.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                category(
                  MyIcons.shieldHeart,
                  lang.settingsSubscription,
                  Routes.settingsSubscription,
                ),
                category(
                  MyIcons.lockClockRounded,
                  lang.settingsBackup,
                  Routes.settingsBackup,
                ),
                const SettingsDivider(),
                category(
                  MyIcons.chatBubbleRound,
                  lang.settingsChats,
                  Routes.settingsChats,
                ),
                category(
                  MyIcons.photoLibraryOutlined,
                  lang.settingsMemories,
                  Routes.settingsMemories,
                ),
                category(
                  MyIcons.notifications,
                  lang.settingsNotification,
                  Routes.settingsNotification,
                ),
                category(
                  MyIcons.sun,
                  lang.settingsAppearance,
                  Routes.settingsAppearance,
                ),
                const SettingsDivider(),
                category(
                  MyIcons.lockOutlineRounded,
                  lang.settingsPrivacy,
                  Routes.settingsPrivacy,
                ),
                category(
                  MyIcons.pieChart,
                  lang.settingsStorageData,
                  Routes.settingsStorage,
                  iconSize: 15,
                ),
                const SettingsDivider(),
                category(
                  MyIcons.helpCircle,
                  lang.settingsHelp,
                  Routes.settingsHelp,
                ),
                if (user.isDeveloper)
                  category(
                    MyIcons.code,
                    'Developer Settings',
                    Routes.settingsDeveloper,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

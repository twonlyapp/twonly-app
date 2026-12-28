import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/username_search.utils.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/settings/components/location_setting.dart';
import 'package:twonly/src/visual/views/settings/components/settings_layout.dart';

class PrivacyView extends StatefulWidget {
  const PrivacyView({super.key});

  @override
  State<PrivacyView> createState() => _PrivacyViewState();
}

class _PrivacyViewState extends State<PrivacyView> {
  bool _isUpdatingLocationSetting = false;
  bool _isUpdatingUsernameSearch = false;

  Future<void> toggleAuthRequirementOnStartup() async {
    final isAuth = await authenticateUser(
      userService.currentUser.screenLockEnabled
          ? context.lang.settingsScreenLockAuthMessageDisable
          : context.lang.settingsScreenLockAuthMessageEnable,
    );
    if (!isAuth) return;
    await UserService.update((u) {
      u.screenLockEnabled = !u.screenLockEnabled;
    });
    setState(() {});
  }

  Future<void> toggleUsernameDiscoverable() async {
    if (_isUpdatingUsernameSearch) return;
    setState(() => _isUpdatingUsernameSearch = true);
    await setUsernameDiscoverable(
      context,
      discoverable: !isUsernameDiscoverable,
    );
    if (mounted) setState(() => _isUpdatingUsernameSearch = false);
  }

  Future<void> toggleTypingIndicators() async {
    await UserService.update((u) {
      u.typingIndicators = !u.typingIndicators;
    });
    setState(() {});
  }

  Future<void> toggleLocationFilter() async {
    if (_isUpdatingLocationSetting) return;
    setState(() => _isUpdatingLocationSetting = true);
    await toggleLocationSetting(
      context,
      enabled: (user) => user.locationFilter,
      set: (user, value) => user.locationFilter = value,
    );
    if (mounted) setState(() => _isUpdatingLocationSetting = false);
  }

  @override
  Widget build(BuildContext context) {
    final subtitleStyle = TextStyle(
      fontSize: 13,
      color: context.color.onSurfaceVariant,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsPrivacy),
      ),
      body: SettingsList(
        children: [
          ListTile(
            title: Text(context.lang.publicProfilePrivacyTitle),
            trailing: const MyIcon(MyIcons.chevronRight),
            onTap: () => context.push(Routes.settingsPrivacyPublicProfile),
          ),
          ListTile(
            title: Text(context.lang.settingsPrivacyBlockUsers),
            trailing: const MyIcon(MyIcons.chevronRight),
            subtitle: StreamBuilder(
              stream: watchRustDatabase(
                (control) => rust_contacts.watchContactsCount(
                  metric: db_contacts.ContactCount.blocked,
                  control: control,
                ),
              ),
              builder: (context, snapshot) {
                if (snapshot.hasData && snapshot.data != null) {
                  return Text(
                    context.lang.settingsPrivacyBlockUsersCount(snapshot.data!),
                  );
                } else {
                  return Text(
                    context.lang.settingsPrivacyBlockUsersCount(0),
                  );
                }
              },
            ),
            onTap: () => context.push(Routes.settingsPrivacyBlockUsers),
          ),
          ListTile(
            title: Text(context.lang.userDiscoverySettingsTitle),
            trailing: const MyIcon(MyIcons.chevronRight),
            onTap: () async {
              await context.push(Routes.settingsPrivacyUserDiscovery);
              setState(() {});
            },
          ),
          ListTile(
            title: Text(context.lang.settingsUsernameDiscoverable),
            subtitle: Text(
              context.lang.settingsUsernameDiscoverableSubtitle,
              style: subtitleStyle,
            ),
            onTap: _isUpdatingUsernameSearch
                ? null
                : toggleUsernameDiscoverable,
            trailing: Switch.adaptive(
              value: isUsernameDiscoverable,
              onChanged: _isUpdatingUsernameSearch
                  ? null
                  : (_) => toggleUsernameDiscoverable(),
            ),
          ),
          const SettingsDivider(),
          ListTile(
            title: Text(context.lang.settingsTypingIndication),
            subtitle: Text(
              context.lang.settingsTypingIndicationSubtitle,
              style: subtitleStyle,
            ),
            onTap: toggleTypingIndicators,
            trailing: Switch.adaptive(
              value: userService.currentUser.typingIndicators,
              onChanged: (a) => toggleTypingIndicators(),
            ),
          ),
          const SettingsDivider(),
          SettingsSectionTitle(context.lang.settingsPrivacyLocation),
          ListTile(
            title: Text(context.lang.locationFilterTitle),
            subtitle: Text(
              context.lang.locationFilterSubtitle,
              style: subtitleStyle,
            ),
            onTap: _isUpdatingLocationSetting ? null : toggleLocationFilter,
            trailing: Switch.adaptive(
              value: userService.currentUser.locationFilter,
              onChanged: _isUpdatingLocationSetting
                  ? null
                  : (_) => toggleLocationFilter(),
            ),
          ),
          const SettingsDivider(),
          ListTile(
            title: Text(context.lang.settingsScreenLock),
            subtitle: Text(
              context.lang.settingsScreenLockSubtitle,
              style: subtitleStyle,
            ),
            onTap: toggleAuthRequirementOnStartup,
            trailing: Switch.adaptive(
              value: userService.currentUser.screenLockEnabled,
              onChanged: (a) => toggleAuthRequirementOnStartup(),
            ),
          ),
        ],
      ),
    );
  }
}

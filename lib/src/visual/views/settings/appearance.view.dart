import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/app_icon.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/custom_color_picker_dialog.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/radio_button.element.dart';
import 'package:twonly/src/visual/elements/twonly_logo.element.dart';
import 'package:twonly/src/visual/views/settings/components/settings_layout.dart';

/// Each language is listed in its own name, so it can be found again after
/// switching to a language the user cannot read.
const _languageNames = {
  'en': 'English',
  'de': 'Deutsch',
  'ar': 'العربية',
  'fr': 'Français',
  'da': 'Dansk',
  'pl': 'Polski',
  'es': 'Español',
  'pt': 'Português',
  'hi': 'हिन्दी',
};

class AppearanceView extends StatefulWidget {
  const AppearanceView({super.key});

  @override
  State<AppearanceView> createState() => _AppearanceViewState();
}

class _AppearanceViewState extends State<AppearanceView> {
  /// Null until the system told which icon is set.
  AppIconColor? _appIcon;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAppIcon());
  }

  Future<void> _loadAppIcon() async {
    try {
      final icon = await AppIconService.load();
      if (mounted) setState(() => _appIcon = icon);
    } catch (error, stackTrace) {
      Log.warn('Could not read the app icon.', error, stackTrace);
    }
  }

  Future<void> _showSelectAppIcon(BuildContext context) async {
    final selected = await showModalBottomSheet<AppIconColor>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _AppIconSheet(selected: _appIcon),
    );
    if (selected == null || selected == _appIcon) return;
    try {
      await AppIconService.change(selected);
      if (mounted) setState(() => _appIcon = selected);
    } catch (error, stackTrace) {
      Log.warn('Could not change the app icon.', error, stackTrace);
      if (context.mounted) {
        showSnackbar(context, context.lang.recoverErrorUnknown);
      }
    }
  }

  Future<void> _showSelectThemeMode(BuildContext context) async {
    ThemeMode? selectedValue = context.read<SettingsChangeProvider>().themeMode;

    // ignore: inference_failure_on_function_invocation
    await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.lang.settingsAppearanceTheme),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioButton<ThemeMode>(
                value: ThemeMode.system,
                groupValue: selectedValue,
                label: context.lang.themeSystemDefault,
                onChanged: (value) {
                  selectedValue = value;
                  Navigator.of(context).pop();
                },
              ),
              RadioButton<ThemeMode>(
                value: ThemeMode.light,
                groupValue: selectedValue,
                label: context.lang.themeLight,
                onChanged: (value) {
                  selectedValue = value;
                  Navigator.of(context).pop();
                },
              ),
              RadioButton<ThemeMode>(
                value: ThemeMode.dark,
                groupValue: selectedValue,
                label: context.lang.themeDark,
                onChanged: (value) {
                  selectedValue = value;
                  Navigator.of(context).pop();
                },
              ),
            ],
          ),
        );
      },
    );
    if (selectedValue != null && context.mounted) {
      await context.read<SettingsChangeProvider>().updateThemeMode(
        selectedValue,
      );
    }
  }

  Future<void> _showSelectLanguage(BuildContext context) async {
    final currentLocale = context.read<SettingsChangeProvider>().locale;

    // A record distinguishes picking the system default (null) from dismissing.
    final selected = await showDialog<({Locale? locale})>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(context.lang.settingsAppearanceLanguage),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioButton<Locale?>(
                value: null,
                groupValue: currentLocale,
                label: context.lang.themeSystemDefault,
                onChanged: (value) {
                  Navigator.of(context).pop((locale: value));
                },
              ),
              for (final locale in supportedLocales)
                RadioButton<Locale?>(
                  value: locale,
                  groupValue: currentLocale,
                  label: _languageName(locale),
                  onChanged: (value) {
                    Navigator.of(context).pop((locale: value));
                  },
                ),
            ],
          ),
        );
      },
    );
    if (selected != null && context.mounted) {
      await context.read<SettingsChangeProvider>().updateLocale(
        selected.locale,
      );
    }
  }

  Future<void> _showSelectPrimaryColor(BuildContext context) async {
    const presetColors = <Color>[
      Color(0xFF57CC99), // Original Twonly Green
      Color(0xFF3A76F0), // Signal Blue
      Color(0xFF9D4EDD), // Purple
      Color(0xFFFF5964), // Coral Red
      Color(0xFFFF9F1C), // Amber Orange
    ];

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final activeColor = context
            .watch<SettingsChangeProvider>()
            .primaryColor;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.lang.settingsAppearancePrimaryColor,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: presetColors.map((color) {
                  final isSelected = activeColor.toARGB32() == color.toARGB32();
                  return GestureDetector(
                    onTap: () async {
                      await context
                          .read<SettingsChangeProvider>()
                          .updatePrimaryColor(color);
                    },
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: color.withValues(alpha: 0.4),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                        border: Border.all(
                          color: isSelected
                              ? context.appColor(AppColor.mediaForeground)
                              : Colors.transparent,
                          width: 3,
                        ),
                      ),
                      child: isSelected
                          ? MyIcon(
                              MyIcons.check,
                              color: context.appColor(AppColor.mediaForeground),
                              size: 24,
                            )
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const SweepGradient(
                      colors: [
                        Colors.red,
                        Colors.yellow,
                        Colors.green,
                        Colors.cyan,
                        Colors.blue,
                        Color(0xFFFF00FF),
                        Colors.red,
                      ],
                    ),
                    border: Border.all(
                      color: context.color.outlineVariant,
                      width: 2,
                    ),
                  ),
                ),
                title: Text(context.lang.customColor),
                trailing: const MyIcon(MyIcons.chevronRight),
                onTap: () async {
                  final pickedValue = await showDialog<int>(
                    context: context,
                    builder: (context) => CustomColorPickerDialog(
                      initialColor: activeColor,
                    ),
                  );
                  if (pickedValue != null && context.mounted) {
                    final pickedColor = Color(pickedValue);
                    await context
                        .read<SettingsChangeProvider>()
                        .updatePrimaryColor(pickedColor);
                    if (context.mounted) {
                      Navigator.of(context).pop();
                    }
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  String _themeModeLabel(BuildContext context, ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return context.lang.themeSystemDefault;
      case ThemeMode.light:
        return context.lang.themeLight;
      case ThemeMode.dark:
        return context.lang.themeDark;
    }
  }

  String _languageName(Locale locale) =>
      _languageNames[locale.languageCode] ?? locale.languageCode;

  @override
  Widget build(BuildContext context) {
    final selectedTheme = context.watch<SettingsChangeProvider>().themeMode;
    final selectedLocale = context.watch<SettingsChangeProvider>().locale;
    final primaryColor = context.watch<SettingsChangeProvider>().primaryColor;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsAppearance),
      ),
      body: StreamBuilder<void>(
        stream: userService.onUserUpdated,
        builder: (context, snapshot) {
          return SettingsList(
            children: [
              ListTile(
                title: Text(context.lang.settingsAppearanceTheme),
                subtitle: Text(
                  _themeModeLabel(context, selectedTheme),
                  style: TextStyle(color: context.color.onSurfaceVariant),
                ),
                onTap: () async {
                  await _showSelectThemeMode(context);
                },
              ),
              ListTile(
                title: Text(context.lang.settingsAppearanceLanguage),
                subtitle: Text(
                  selectedLocale == null
                      ? context.lang.themeSystemDefault
                      : _languageName(selectedLocale),
                  style: TextStyle(color: context.color.onSurfaceVariant),
                ),
                onTap: () async {
                  await _showSelectLanguage(context);
                },
              ),
              ListTile(
                title: Text(context.lang.settingsAppearancePrimaryColor),
                trailing: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: primaryColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: context.color.outlineVariant,
                      width: 1.5,
                    ),
                  ),
                ),
                onTap: () async {
                  await _showSelectPrimaryColor(context);
                },
              ),
              ListTile(
                title: Text(context.lang.settingsAppIcon),
                trailing: _appIcon == null
                    ? null
                    : _AppIconPreview(icon: _appIcon!, size: 32),
                onTap: () async {
                  await _showSelectAppIcon(context);
                },
              ),
              SwitchListTile.adaptive(
                title: Text(context.lang.settingsNewsShortcut),
                value: !userService.currentUser.showNewsShortcut,
                onChanged: (value) => UserService.update(
                  (user) => user.showNewsShortcut = !value,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AppIconSheet extends StatelessWidget {
  const _AppIconSheet({required this.selected});

  final AppIconColor? selected;

  String _label(BuildContext context, AppIconColor icon) => switch (icon) {
    AppIconColor.green => context.lang.appIconGreen,
    AppIconColor.dark => context.lang.appIconDark,
    AppIconColor.white => context.lang.appIconWhite,
    AppIconColor.mint => context.lang.appIconMint,
  };

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                context.lang.settingsAppIcon,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final icon in AppIconColor.values)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: icon == selected,
                      child: InkWell(
                        key: ValueKey(icon),
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.of(context).pop(icon),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    width: 3,
                                    color: icon == selected
                                        ? context.color.primary
                                        : Colors.transparent,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: _AppIconPreview(icon: icon, size: 56),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _label(context, icon),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIconPreview extends StatelessWidget {
  const _AppIconPreview({required this.icon, required this.size});

  final AppIconColor icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.225),
        border: Border.all(color: context.color.outlineVariant),
      ),
      decoration: BoxDecoration(
        color: icon.background,
        borderRadius: BorderRadius.circular(size * 0.225),
      ),
      child: TwonlyLogo(color: icon.links, size: size * 0.79),
    );
  }
}

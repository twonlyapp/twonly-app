import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/my_icons.element.dart';

export 'package:twonly/src/visual/elements/my_icons.element.dart';

/// An [Icon] from the app's own icon font.
///
/// scripts/generate_icon_font.py explains how to add one.
class MyIcon extends StatelessWidget {
  const MyIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.shadows,
    this.semanticLabel,
    this.textDirection,
    this.applyTextScaling,
  });

  final MyIcons icon;
  final double? size;
  final Color? color;
  final List<Shadow>? shadows;
  final String? semanticLabel;
  final TextDirection? textDirection;
  final bool? applyTextScaling;

  static const actionIconTheme = ActionIconThemeData(
    backButtonIconBuilder: _back,
    closeButtonIconBuilder: _close,
  );

  static Widget _back(BuildContext context) {
    final platform = Theme.of(context).platform;
    final apple =
        !kIsWeb &&
        (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);
    return MyIcon(
      apple ? MyIcons.arrowBackIosNewRounded : MyIcons.arrowBack,
      semanticLabel: defaultTargetPlatform == TargetPlatform.android
          ? MaterialLocalizations.of(context).backButtonTooltip
          : null,
    );
  }

  static Widget _close(BuildContext context) => MyIcon(
    MyIcons.close,
    semanticLabel: defaultTargetPlatform == TargetPlatform.android
        ? MaterialLocalizations.of(context).closeButtonTooltip
        : null,
  );

  @override
  Widget build(BuildContext context) => Icon(
    icon.data,
    size: size,
    color: color,
    shadows: shadows,
    semanticLabel: semanticLabel,
    textDirection: textDirection,
    applyTextScaling: applyTextScaling,
  );
}

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/utils/misc.dart';

/// Shown next to the name of a muted contact or group.
class MutedIcon extends StatelessWidget {
  const MutedIcon({super.key, this.size = 14});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: context.lang.contactMuteNotifications,
      child: FaIcon(
        FontAwesomeIcons.bellSlash,
        size: size,
        color: context.color.onSurfaceVariant,
      ),
    );
  }
}

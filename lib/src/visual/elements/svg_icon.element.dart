import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

class SvgIcons {
  static const String verifiedGreen =
      'assets/icons/verified_badge_green.svg.vec';
  static const String verifiedRed = 'assets/icons/verified_badge_red.svg.vec';

  static String verifiedNumeric(int value) {
    if (value >= 4) {
      return verifiedGreen;
    }
    return 'assets/icons/verification_badge_numeric/verified_badge_$value.svg.vec';
  }
}

class SvgIcon extends StatelessWidget {
  const SvgIcon({
    required this.assetPath,
    super.key,
    this.size = 24.0,
    this.color,
    this.renderingStrategy = RenderingStrategy.picture,
  });
  final String assetPath;
  final double? size;
  final Color? color;
  final RenderingStrategy renderingStrategy;

  @override
  Widget build(BuildContext context) {
    final filter = color != null
        ? ColorFilter.mode(color!, BlendMode.srcIn)
        : null;

    if (assetPath.endsWith('.vec')) {
      return SvgPicture(
        AssetBytesLoader(assetPath),
        renderingStrategy: renderingStrategy,
        width: size,
        height: size,
        colorFilter: filter,
      );
    }

    return SvgPicture.asset(
      assetPath,
      renderingStrategy: renderingStrategy,
      width: size,
      height: size,
      colorFilter: filter,
    );
  }
}

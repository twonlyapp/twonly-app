import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// The logo's two chain links, as SVG paths in a 640 by 640 viewbox.
///
/// `scripts/generate_app_icons.py` draws the app icons from the same paths.
abstract final class TwonlyLogoPaths {
  static const double viewBox = 640;

  static const upperLink =
      'M262.8 245.9C271.5 248.3 279.7 252.9 286.5 259.7L302.1 275.4 '
      'C305.8 279 308.7 283 311.1 287.2C293.3 316.4 297 355 322.2 380.3 '
      'L337.9 395.9C367.4 425.5 415.4 425.5 445 395.9L522 318.9 '
      'C551.6 289.3 551.6 241.3 522 211.8L506.4 196.1 '
      'C476.8 166.6 428.8 166.6 399.2 196.1L386.6 208.8 '
      'C383.9 205.6 381 202.5 378 199.5L362.4 183.9 '
      'C355.5 177 348.2 170.9 340.6 165.5L354.6 151.5 '
      'C408.8 97.3 496.8 97.3 551 151.5L566.6 167.1 '
      'C620.8 221.4 620.8 309.3 566.6 363.5L489.6 440.5 '
      'C435.4 494.7 347.5 494.7 293.2 440.5L277.6 424.9 '
      'C228.9 376.1 223.9 300.2 262.8 245.9Z';

  static const lowerLink =
      'M73.4 276.5L150.4 199.5C204.6 145.3 292.5 145.3 346.8 199.5 '
      'L362.4 215.1C411.1 263.9 416.1 339.8 377.2 394.1 '
      'C368.5 391.7 360.3 387.1 353.5 380.3L337.9 364.6 '
      'C334.2 361 331.3 357 328.9 352.8C346.7 323.6 343 285 317.8 259.7 '
      'L302.1 244.1C272.6 214.5 224.6 214.5 195 244.1L118 321.1 '
      'C88.4 350.7 88.4 398.7 118 428.2L133.6 443.9 '
      'C163.2 473.4 211.2 473.4 240.8 443.9L253.4 431.2 '
      'C256.1 434.4 259 437.5 262 440.5L277.6 456.1 '
      'C284.5 463 291.8 469.1 299.4 474.5L285.4 488.5 '
      'C231.2 542.7 143.2 542.7 89 488.5L73.4 472.9 '
      'C19.2 418.6 19.2 330.7 73.4 276.5Z';

  /// The middle of each link, which the animations turn them about.
  static const upperPivot = Offset(422, 296);
  static const lowerPivot = Offset(218, 344);

  static const upperAlignment = Alignment(
    422 * 2 / viewBox - 1,
    296 * 2 / viewBox - 1,
  );
  static const lowerAlignment = Alignment(
    218 * 2 / viewBox - 1,
    344 * 2 / viewBox - 1,
  );

  static String svg(List<String> links) =>
      '<svg viewBox="0 0 640 640">'
      '${links.map((link) => '<path d="$link" fill="white"/>').join()}</svg>';
}

/// The logo in a single color.
class TwonlyLogo extends StatelessWidget {
  const TwonlyLogo({required this.color, required this.size, super.key});

  static final String _svg = TwonlyLogoPaths.svg(const [
    TwonlyLogoPaths.upperLink,
    TwonlyLogoPaths.lowerLink,
  ]);

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _svg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/twonly_logo.element.dart';

class LinkLogoAnimation extends StatefulWidget {
  const LinkLogoAnimation({
    required this.color,
    super.key,
    this.size = 130,
  });

  final double size;
  final Color color;

  @override
  State<LinkLogoAnimation> createState() => _LinkLogoAnimationState();
}

class _LinkLogoAnimationState extends State<LinkLogoAnimation>
    with SingleTickerProviderStateMixin {
  static final String _upperSvg = TwonlyLogoPaths.svg(const [
    TwonlyLogoPaths.upperLink,
  ]);
  static final String _lowerSvg = TwonlyLogoPaths.svg(const [
    TwonlyLogoPaths.lowerLink,
  ]);

  late AnimationController _controller;
  late Animation<double> _rotation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    )..repeat(reverse: true);

    _rotation =
        Tween<double>(
          begin: -2.0 * (math.pi / 180.0),
          end: 2.0 * (math.pi / 180.0),
        ).animate(
          CurvedAnimation(
            parent: _controller,
            curve: Curves.easeInOut,
          ),
        );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _rotation,
        builder: (context, child) {
          return Stack(
            children: [
              Positioned.fill(
                child: Transform(
                  alignment: TwonlyLogoPaths.upperAlignment,
                  transform: Matrix4.identity()..rotateZ(_rotation.value),
                  child: SvgPicture.string(
                    _upperSvg,
                    colorFilter: ColorFilter.mode(
                      widget.color,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Transform(
                  alignment: TwonlyLogoPaths.lowerAlignment,
                  transform: Matrix4.identity()..rotateZ(-_rotation.value),
                  child: SvgPicture.string(
                    _lowerSvg,
                    colorFilter: ColorFilter.mode(
                      widget.color,
                      BlendMode.srcIn,
                    ),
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

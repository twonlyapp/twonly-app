import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/twonly_logo.element.dart';

/// The pictures are laid out at this size, whatever the screen, and scaled.
const double posterSize = 360;

/// The width and height of an exported picture.
const double posterPixels = 1080;

// The pictures leave the app, so they keep twonly's green in every theme.
const _green = Color(0xFF1E9E68);
const _darkGreen = Color(0xFF0A5537);
const _ink = Color(0xFF06331F);
const _mint = Color(0xFFDDF5E8);
const _neon = Color(0xFF6CF5B4);

/// The user's profile link. Only shown, the link itself is shared as text.
class LinkPoster extends StatelessWidget {
  const LinkPoster({required this.link, required this.displayName, super.key});

  final String link;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    return _PosterCanvas(
      colors: const [_green, _darkGreen],
      logoColor: Colors.white.withValues(alpha: 0.07),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
            ),
            child: const AvatarIcon(myAvatar: true, fontSize: 48),
          ),
          const SizedBox(height: 18),
          _PosterText(displayName, size: 28, color: Colors.white, width: 300),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(18),
            ),
            child: _PosterText(
              link.replaceFirst('https://', ''),
              size: 18,
              color: Colors.white,
              weight: FontWeight.w600,
              width: 270,
            ),
          ),
        ],
      ),
    );
  }
}

/// The user's QR code with their avatar in its center.
class QrCodePoster extends StatelessWidget {
  const QrCodePoster({
    required this.link,
    required this.displayName,
    required this.username,
    super.key,
  });

  final String link;
  final String displayName;
  final String username;

  @override
  Widget build(BuildContext context) {
    return _PosterCanvas(
      colors: const [Colors.white, _mint],
      logoColor: _green.withValues(alpha: 0.08),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _PosterQrCode(link: link, size: 220, showAvatar: true),
          const SizedBox(height: 14),
          _PosterText(displayName, size: 24, color: _ink, width: 300),
          if (displayName != username)
            _PosterText(
              '@$username',
              size: 15,
              color: _green,
              weight: FontWeight.w600,
              width: 300,
            ),
          const SizedBox(height: 6),
          _PosterText(
            context.lang.shareProfileScanMe,
            size: 13,
            color: _ink.withValues(alpha: 0.7),
            weight: FontWeight.w500,
            width: 300,
          ),
        ],
      ),
    );
  }
}

/// A profile picture for other apps. They crop it to a circle, so everything
/// has to stay within the circle that fits into the square.
class ContactMePoster extends StatelessWidget {
  const ContactMePoster({required this.username, super.key});

  final String username;

  @override
  Widget build(BuildContext context) {
    return _PosterCanvas(
      colors: const [_green, _ink],
      logoColor: Colors.white.withValues(alpha: 0.05),
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          const Positioned.fill(child: CustomPaint(painter: _HaloPainter())),
          Column(
            children: [
              const SizedBox(height: 40),
              SizedBox.square(
                dimension: _HaloPainter.avatarSize,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Positioned.fill(
                      child: ClipOval(
                        child: ColoredBox(
                          color: _mint,
                          child: AvatarIcon(
                            myAvatar: true,
                            fontSize: _HaloPainter.avatarSize / 2,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -10,
                      bottom: -4,
                      child: Container(
                        width: 58,
                        height: 58,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _green,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                        ),
                        child: const TwonlyLogo(color: Colors.white, size: 38),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              _PosterText(
                context.lang.shareProfileContactMe,
                size: 30,
                color: Colors.white,
                width: 290,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _neon,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: _PosterText(
                    '@$username',
                    size: 19,
                    color: _ink,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A glow and rings that spread out from the avatar.
class _HaloPainter extends CustomPainter {
  const _HaloPainter();

  static const double avatarSize = 164;
  static const _center = Offset(posterSize / 2, 40 + avatarSize / 2);

  @override
  void paint(Canvas canvas, Size size) {
    final glow = Rect.fromCircle(center: _center, radius: 190);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [_neon.withValues(alpha: 0.55), _neon.withValues(alpha: 0)],
        ).createShader(glow),
    );
    for (var ring = 1; ring <= 5; ring++) {
      canvas.drawCircle(
        _center,
        avatarSize / 2 + 6 + ring * 24,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.24 - ring * 0.04),
      );
    }
    final edge = Rect.fromCircle(center: _center, radius: avatarSize / 2 + 6);
    canvas.drawCircle(
      _center,
      avatarSize / 2 + 6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..shader = const SweepGradient(
          colors: [Colors.white, _neon, _green, _neon, Colors.white],
        ).createShader(edge),
    );
  }

  @override
  bool shouldRepaint(_HaloPainter oldDelegate) => false;
}

/// The user's twonly Score, with their username and a QR code to join them
/// unless [username] is null.
class ScorePoster extends StatelessWidget {
  const ScorePoster({
    required this.score,
    required this.link,
    required this.username,
    super.key,
  });

  final String score;
  final String link;
  final String? username;

  @override
  Widget build(BuildContext context) {
    final username = this.username;
    return _PosterCanvas(
      colors: const [_darkGreen, _ink],
      logoColor: Colors.white.withValues(alpha: 0.05),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            const Spacer(),
            MyIcon(
              MyIcons.trophy,
              size: username == null ? 60 : 44,
              color: const Color(0xFFFFC94C),
            ),
            const SizedBox(height: 10),
            _PosterText(
              score,
              size: username == null ? 88 : 68,
              color: Colors.white,
              width: 300,
            ),
            _PosterText(
              context.lang.shareProfileMyScore,
              size: username == null ? 24 : 20,
              color: _mint,
              weight: FontWeight.w600,
              width: 300,
            ),
            const Spacer(),
            if (username == null)
              const TwonlyLogo(color: Colors.white, size: 44)
            else
              Row(
                children: [
                  _PosterQrCode(link: link, size: 96),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PosterText(
                          '@$username',
                          size: 20,
                          color: Colors.white,
                          width: 190,
                          alignment: AlignmentDirectional.centerStart,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.lang.shareProfileScanMe,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            color: Colors.white.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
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

class _PosterCanvas extends StatelessWidget {
  const _PosterCanvas({
    required this.colors,
    required this.logoColor,
    required this.child,
  });

  final List<Color> colors;
  final Color logoColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withNoTextScaling(
      child: Container(
        width: posterSize,
        height: posterSize,
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              right: -90,
              top: -80,
              child: Transform.rotate(
                angle: 0.35,
                child: TwonlyLogo(color: logoColor, size: 280),
              ),
            ),
            Positioned(
              left: -100,
              bottom: -90,
              child: Transform.rotate(
                angle: 0.35,
                child: TwonlyLogo(color: logoColor, size: 260),
              ),
            ),
            Positioned.fill(child: child),
          ],
        ),
      ),
    );
  }
}

/// One line that shrinks instead of leaving [width], or its parent.
class _PosterText extends StatelessWidget {
  const _PosterText(
    this.text, {
    required this.size,
    required this.color,
    this.width,
    this.weight = FontWeight.w800,
    this.alignment = Alignment.center,
  });

  final String text;
  final double size;
  final Color color;
  final double? width;
  final FontWeight weight;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: Text(
          text,
          maxLines: 1,
          style: TextStyle(
            fontSize: size,
            height: 1.25,
            color: color,
            fontWeight: weight,
          ),
        ),
      ),
    );
  }
}

class _PosterQrCode extends StatelessWidget {
  const _PosterQrCode({
    required this.link,
    required this.size,
    this.showAvatar = false,
  });

  final String link;
  final double size;
  final bool showAvatar;

  @override
  Widget build(BuildContext context) {
    final padding = size * 0.08;
    final qr = QrCode.fromData(
      data: link,
      // The avatar covers a part of the code, which the highest level makes
      // up for.
      errorCorrectLevel: showAvatar
          ? QrErrorCorrectLevel.H
          : QrErrorCorrectLevel.M,
    );
    // Whole modules, so that none is cut. Codes have an odd number of them.
    final avatarArea = 9 * (size - 2 * padding) / qr.moduleCount;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.1),
        boxShadow: [
          BoxShadow(
            color: _ink.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          QrImageView.withQr(
            qr: qr,
            size: size,
            padding: EdgeInsets.all(padding),
            eyeStyle: const QrEyeStyle(color: _ink, borderRadius: 2),
            dataModuleStyle: const QrDataModuleStyle(
              color: _ink,
              borderRadius: 2,
            ),
          ),
          if (showAvatar)
            Container(
              width: avatarArea,
              height: avatarArea,
              color: Colors.white,
              child: AvatarIcon(
                myAvatar: true,
                fontSize: (avatarArea - 6) / 2,
              ),
            ),
        ],
      ),
    );
  }
}

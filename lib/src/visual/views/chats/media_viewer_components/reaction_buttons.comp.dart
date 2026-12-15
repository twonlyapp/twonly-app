import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/emoji_picker.bottom.dart';
import 'package:twonly/src/visual/components/reactions_builder.comp.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/emoji_reactions_row.comp.dart';

class ReactionButtons extends StatefulWidget {
  const ReactionButtons({
    required this.show,
    required this.textInputFocused,
    required this.textInputTop,
    required this.mediaViewerDistanceFromBottom,
    required this.messageId,
    required this.groupId,
    required this.emojiKey,
    required this.hide,
    super.key,
  });

  final double mediaViewerDistanceFromBottom;
  final bool show;
  final bool textInputFocused;

  /// How far above the bottom the reply input ends while [textInputFocused].
  /// The reactions sit on top of it, so they follow it up with the keyboard.
  final double textInputTop;
  final GlobalKey<EmojiFloatWidgetState> emojiKey;
  final String messageId;
  final String groupId;
  final void Function() hide;

  @override
  State<ReactionButtons> createState() => _ReactionButtonsState();
}

class _ReactionButtonsState extends State<ReactionButtons> {
  /// Above and below the emojis, a margin that still takes taps.
  static const double _rowPadding = 32;

  final GlobalKey _keyEmojiPicker = GlobalKey();
  bool _renderAnimations = false;

  List<String> selectedEmojis = EmojiAnimationComp.animatedIcons.keys
      .toList()
      .sublist(0, 6);

  @override
  void initState() {
    super.initState();
    _renderAnimations = widget.show;
    initAsync();
  }

  @override
  void didUpdateWidget(ReactionButtons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.show != oldWidget.show) {
      _renderAnimations = widget.show;
    }
  }

  Future<void> initAsync() async {
    if (userService.currentUser.preSelectedEmojies != null) {
      selectedEmojis = userService.currentUser.preSelectedEmojies!;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final firstRowEmojis = selectedEmojis.take(6).toList();
    final secondRowEmojis = selectedEmojis.length > 6
        ? selectedEmojis.skip(6).toList()
        : [];

    final show = widget.show;

    // The row's own padding is half the gap above the input.
    final targetBottom = widget.textInputFocused
        ? widget.textInputTop - _rowPadding / 2
        : widget.mediaViewerDistanceFromBottom;

    final bottomPosition = show
        ? targetBottom
        : widget.mediaViewerDistanceFromBottom - 20;

    final targetOpacity = show ? 1.0 : 0.0;
    final isIgnoring = !show;

    // While replying it moves with the keyboard, frame by frame, which an
    // animation of its own would only trail behind.
    final positionDuration = show && !widget.textInputFocused
        ? const Duration(milliseconds: 200)
        : Duration.zero;

    final opacityDuration = show
        ? const Duration(milliseconds: 150)
        : Duration.zero;

    return AnimatedPositioned(
      duration: positionDuration, // Animation duration
      bottom: bottomPosition,
      left: 0,
      right: 0,
      curve: Curves.linearToEaseOut,
      child: IgnorePointer(
        ignoring: isIgnoring,
        child: AnimatedOpacity(
          opacity: targetOpacity, // Fade in/out
          duration: opacityDuration,
          child: Container(
            color: Colors.transparent,
            padding: const EdgeInsets.symmetric(vertical: _rowPadding),
            child: ReactionsBuilder(
              messageIds: [widget.messageId],
              builder: (context, reactions) {
                final selected = {
                  for (final reaction in reactions)
                    if (reaction.senderId == null) reaction.emoji,
                };
                return Column(
                  children: [
                    if (secondRowEmojis.isNotEmpty)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: secondRowEmojis
                            .map(
                              (emoji) => EmojiReactionWidget(
                                messageId: widget.messageId,
                                groupId: widget.groupId,
                                hide: widget.hide,
                                show: _renderAnimations,
                                emoji: emoji as String,
                                emojiKey: widget.emojiKey,
                                selected: selected.contains(emoji),
                                compact: widget.textInputFocused,
                              ),
                            )
                            .toList(),
                      ),
                    if (secondRowEmojis.isNotEmpty) const SizedBox(height: 15),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ...firstRowEmojis.map(
                          (emoji) => EmojiReactionWidget(
                            messageId: widget.messageId,
                            groupId: widget.groupId,
                            hide: widget.hide,
                            show: _renderAnimations,
                            emoji: emoji,
                            emojiKey: widget.emojiKey,
                            selected: selected.contains(emoji),
                            compact: widget.textInputFocused,
                          ),
                        ),
                        GestureDetector(
                          key: _keyEmojiPicker,
                          onTap: () async {
                            final layer =
                                // ignore: inference_failure_on_function_invocation
                                await showModalBottomSheet(
                                      isScrollControlled: true,
                                      context: context,
                                      backgroundColor: context.color.surface,
                                      builder: (context) {
                                        return const EmojiPickerBottom();
                                      },
                                    )
                                    as EmojiLayerData?;
                            if (layer == null || !mounted) return;
                            await sendReaction(
                              widget.groupId,
                              widget.messageId,
                              layer.text,
                            );
                            if (!mounted) return;
                            widget.emojiKey.currentState?.spawn(
                              getGlobalOffset(_keyEmojiPicker),
                              layer.text,
                            );
                            widget.hide();
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: context.color.surfaceContainer.withAlpha(
                                100,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.all(8),
                            child: FaIcon(
                              FontAwesomeIcons.ellipsisVertical,
                              size: widget.textInputFocused ? 20 : 24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class EmojiFloatWidget extends StatefulWidget {
  const EmojiFloatWidget({
    super.key,
  });
  @override
  EmojiFloatWidgetState createState() => EmojiFloatWidgetState();
}

class EmojiFloatWidgetState extends State<EmojiFloatWidget>
    with SingleTickerProviderStateMixin {
  final List<_Particle> _particles = [];
  late final Ticker _ticker;
  final Random _rnd = Random();
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  void _tick(Duration elapsed) {
    if (_particles.isEmpty) {
      _ticker.stop();
      _lastTick = Duration.zero;
      return;
    }

    final dt = (_lastTick == Duration.zero)
        ? 0.016
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;

    for (final p in List<_Particle>.from(_particles)) {
      p.update(dt);
      if (p.isDead) _particles.remove(p);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// Call this to spawn the emoji animation from a global screen position.
  void spawn(Offset globalPosition, String emoji) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPosition);
    const spawnCount = 10;
    final life = const Duration(milliseconds: 2000).inMilliseconds / 1000.0;

    for (var i = 0; i < spawnCount; i++) {
      final dx = (_rnd.nextDouble() - 0.5) * 220;
      final vx = dx;
      final vy = -(100 + _rnd.nextDouble() * 80);
      final rot = (_rnd.nextDouble() - 0.5) * 2;
      final scale = 0.9 + _rnd.nextDouble() * 0.6;

      _particles.add(
        _Particle(
          emoji: emoji,
          x: local.dx,
          y: local.dy,
          vx: vx,
          vy: vy,
          rotation: rot,
          lifetime: life,
          scale: scale,
        ),
      );
    }
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else {
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _ParticlePainter(
          List<_Particle>.from(_particles),
          context.appColor(AppColor.mediaBackground),
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _Particle {
  _Particle({
    required this.emoji,
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.rotation,
    required this.lifetime,
    required this.scale,
  });
  final String emoji;
  double x;
  double y;
  double vx;
  double vy;
  double rotation;
  double age = 0;
  final double lifetime;
  final double scale;
  bool get isDead => age >= lifetime;

  void update(double dt) {
    age += dt;
    // vertical-only motion emphasis: mild gravity slows ascent then gently pulls down
    vy += 100 * dt; // gravity (positive = down)
    // slight horizontal drag to reduce sideways drift
    vx *= 1 - 3.0 * dt;
    // integrate position
    x += vx * dt;
    y += vy * dt;
    // slow rotation decay
    rotation *= 1 - 1.5 * dt;
  }

  double get progress => (age / lifetime).clamp(0.0, 1.0);

  // opacity falls from 1 -> 0 as particle ages
  double get opacity => (1.0 - progress).clamp(0.0, 1.0);

  // scale can gently grow then shrink; here we slightly increase early
  double get currentScale {
    final p = progress;
    if (p < 0.5) return scale * (1.0 + 0.3 * (p / 0.5));
    return scale * (1.3 - 0.3 * ((p - 0.5) / 0.5));
  }
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.particles, this.particleColor);
  final List<_Particle> particles;
  final Color particleColor;

  static final _textPainter = TextPainter(textDirection: TextDirection.ltr);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      final tp = TextSpan(
        text: p.emoji,
        style: TextStyle(
          fontSize: 24 * p.currentScale,
          color: particleColor.withValues(alpha: p.opacity),
          fontFamily: Platform.isAndroid ? 'sans-serif' : null,
          fontFamilyFallback: Platform.isAndroid
              ? const ['NotoColorEmoji']
              : null,
        ),
      );
      _textPainter
        ..text = tp
        ..layout();
      canvas
        ..save()
        ..translate(
          p.x - _textPainter.width / 2,
          p.y - _textPainter.height / 2,
        )
        ..rotate(p.rotation);
      _textPainter.paint(canvas, Offset.zero);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) => true;
}

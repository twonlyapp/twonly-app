import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/reactive_tap_feedback.element.dart';

/// The bar at the bottom of the home view: a floating, frosted pill with one
/// entry per page. Tapping an entry opens its page, and dragging along the
/// bar slides the pages with the finger.
///
/// The indicator's two ends move on springs of their own, the leading one
/// quicker, so it stretches toward where it goes and snaps together when it
/// arrives. While a finger is on the bar a glow follows it and the icons
/// near it swell, lift and lean into the drag.
class HomeNavigationBar extends StatefulWidget {
  const HomeNavigationBar({
    required this.pageController,
    required this.currentIndex,
    required this.onSelect,
    this.dragEnabled = true,
    this.trailing,
    super.key,
  });

  /// The controller of the home pages, read for the indicator's position
  /// and moved while the bar is dragged.
  final PageController pageController;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final bool dragEnabled;

  /// A round button at the end of the bar that belongs to the first page,
  /// such as starting a new chat. It shows while that page does and gives
  /// way as the pages slide on, the pill growing into its place.
  final Widget? trailing;

  /// Height of the pill and of the [trailing] button.
  static const double height = 58;

  /// How a press swells the bar and settles back. Shared with other floating
  /// controls, such as the chat composer, so they move the same way.
  static const SpringDescription pressSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 18,
  );

  /// Space between the pill and the [trailing] button.
  static const double trailingGap = 10;

  static const double _maxWidth = 340;
  static const double _sidePadding = 20;
  static const double _bottomPadding = 10;

  /// Empty space above the pill, part of the bar's height. The camera
  /// preview reaches into it, to the pill's top edge, which leaves the
  /// picture room to fill the full width on more screens.
  static const double topPadding = 6;

  /// How much of the bottom of the screen, above the safe area, the camera
  /// preview leaves to the bar: the pill and the space below it. The editor
  /// opened from the camera keeps this much free below the media, so the
  /// picture keeps its size.
  static const double occupiedHeight = height + _bottomPadding;

  /// Where the center of the [trailing] button is when it is fully shown,
  /// measured from the end edge of a screen [screenWidth] wide whose safe
  /// area has [padding], so other buttons can line up above it.
  static double trailingCenterFromEnd(double screenWidth, EdgeInsets padding) {
    final available =
        screenWidth - padding.left - padding.right - 2 * _sidePadding;
    const slot = trailingGap + height;
    final pill = math.min(available - slot, _maxWidth);
    final free = available - pill - slot;
    // The safe area of the end edge, whichever side that is.
    final endInset = math.max(padding.left, padding.right);
    return endInset + _sidePadding + free / 2 + height / 2;
  }

  /// The distance from the bottom of the screen to the top of the pill.
  static double topFromBottom(EdgeInsets padding) =>
      padding.bottom + _bottomPadding + height;

  @override
  State<HomeNavigationBar> createState() => _HomeNavigationBarState();
}

/// Keeps touches that start below the bar's pill from reaching the pages
/// underneath, so the system's swipe up to leave the app does not scroll
/// them. It lies behind the [child], whose own buttons keep working.
class HomeBarSwipeGuard extends StatelessWidget {
  const HomeBarSwipeGuard({
    required this.barShown,
    required this.child,
    super.key,
  });

  /// While the bar is hidden only the system's gesture area is guarded.
  final bool barShown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height:
              MediaQuery.paddingOf(context).bottom +
              (barShown ? HomeNavigationBar._bottomPadding : 0),
          child: const Listener(behavior: HitTestBehavior.opaque),
        ),
        child,
      ],
    );
  }
}

class _HomeNavigationBarState extends State<HomeNavigationBar>
    with TickerProviderStateMixin {
  static const double _maxWidth = HomeNavigationBar._maxWidth;
  static const double _inset = 5;
  static const double _height = HomeNavigationBar.height;
  static const int _count = 3;

  static const SpringDescription _pressSpring = HomeNavigationBar.pressSpring;
  static const SpringDescription _leanSpring = SpringDescription(
    mass: 1,
    stiffness: 260,
    damping: 14,
  );

  /// Stiffness of the indicator's leading and trailing ends, and how much
  /// of the critical damping each gets: the trailing end lags and settles
  /// with a small overshoot.
  static const double _leadStiffness = 900;
  static const double _trailStiffness = 260;
  static const double _dampingRatio = 0.72;

  /// 0 at rest, 1 while a finger is on the bar.
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );

  /// How the icons lean, from the drag's speed and direction; 0 when still.
  late final AnimationController _lean = AnimationController.unbounded(
    vsync: this,
  );

  late final Ticker _edgeTicker = createTicker(_stepEdges);
  Duration _lastTick = Duration.zero;

  /// The indicator's ends, in the bar's coordinates, and their speeds.
  double? _left;
  double? _right;
  double _leftVelocity = 0;
  double _rightVelocity = 0;

  /// The page the drag currently shows, in pages.
  double? _dragPage;
  bool _dragging = false;
  double _segmentWidth = 1;
  int _pointers = 0;

  /// Where the finger is along the bar, in the bar's coordinates.
  double? _fingerX;

  /// The entry a tap or a released drag is heading for. Until the pages get
  /// there its label is the one shown, so the entries passed on the way do
  /// not flash theirs.
  int? _heading;

  bool get _isRtl => Directionality.of(context) == TextDirection.rtl;

  double get _page {
    final controller = widget.pageController;
    if (controller.hasClients && controller.position.haveDimensions) {
      return controller.page ?? widget.currentIndex.toDouble();
    }
    return widget.currentIndex.toDouble();
  }

  /// The page as a position from the left of the bar, in entries.
  double get _visualPage {
    final page = _page.clamp(0.0, _count - 1.0);
    return _isRtl ? _count - 1 - page : page;
  }

  @override
  void initState() {
    super.initState();
    widget.pageController.addListener(_kickEdges);
  }

  @override
  void didUpdateWidget(HomeNavigationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageController != widget.pageController) {
      oldWidget.pageController.removeListener(_kickEdges);
      widget.pageController.addListener(_kickEdges);
    }
    if (oldWidget.currentIndex != widget.currentIndex) _kickEdges();
  }

  @override
  void dispose() {
    widget.pageController.removeListener(_kickEdges);
    _edgeTicker.dispose();
    _press.dispose();
    _lean.dispose();
    super.dispose();
  }

  void _kickEdges() {
    final heading = _heading;
    final controller = widget.pageController;
    // Arrived, or the user took the pages over with a swipe of their own.
    if (heading != null &&
        ((_page - heading).abs() < 0.01 ||
            (controller.hasClients &&
                controller.position.userScrollDirection !=
                    ScrollDirection.idle))) {
      setState(() => _heading = null);
    }
    if (!_edgeTicker.isActive) {
      _lastTick = Duration.zero;
      _edgeTicker.start();
    }
  }

  /// Moves both ends of the indicator a frame closer to the entry under the
  /// current page. The end on the side it travels to is stiffer.
  void _stepEdges(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 1 / 60
        : math.min((elapsed - _lastTick).inMicroseconds / 1e6, 1 / 30);
    _lastTick = elapsed;

    final targetLeft = _inset + _visualPage * _segmentWidth;
    final targetRight = targetLeft + _segmentWidth;
    final left = _left ?? targetLeft;
    final right = _right ?? targetRight;
    final movingRight = targetLeft > left;

    double step(double pos, double vel, double target, double stiffness) {
      final damping = 2 * math.sqrt(stiffness) * _dampingRatio;
      return vel + ((target - pos) * stiffness - vel * damping) * dt;
    }

    _leftVelocity = step(
      left,
      _leftVelocity,
      targetLeft,
      movingRight ? _trailStiffness : _leadStiffness,
    );
    _rightVelocity = step(
      right,
      _rightVelocity,
      targetRight,
      movingRight ? _leadStiffness : _trailStiffness,
    );
    var nextLeft = left + _leftVelocity * dt;
    var nextRight = right + _rightVelocity * dt;
    // The pill never turns inside out, however hard it is flicked.
    if (nextRight - nextLeft < _segmentWidth * 0.6) {
      final center = (nextLeft + nextRight) / 2;
      nextLeft = center - _segmentWidth * 0.3;
      nextRight = center + _segmentWidth * 0.3;
    }

    final settled =
        (nextLeft - targetLeft).abs() < 0.2 &&
        (nextRight - targetRight).abs() < 0.2 &&
        _leftVelocity.abs() < 2 &&
        _rightVelocity.abs() < 2;
    setState(() {
      if (settled) {
        _left = targetLeft;
        _right = targetRight;
        _leftVelocity = 0;
        _rightVelocity = 0;
      } else {
        _left = nextLeft;
        _right = nextRight;
      }
    });
    if (settled) _edgeTicker.stop();
  }

  void _springTo(
    AnimationController controller,
    SpringDescription spring,
    double target,
  ) {
    controller.animateWith(
      SpringSimulation(spring, controller.value, target, controller.velocity),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers++;
    setState(() => _fingerX = event.localPosition.dx);
    _springTo(_press, _pressSpring, 1);
  }

  void _onPointerMove(PointerMoveEvent event) {
    setState(() => _fingerX = event.localPosition.dx);
  }

  void _onPointerUp(PointerEvent event) {
    _pointers = math.max(0, _pointers - 1);
    if (_pointers > 0) return;
    _springTo(_press, _pressSpring, 0);
    _springTo(_lean, _leanSpring, 0);
  }

  void _select(int index) {
    if (index != widget.currentIndex) HapticFeedback.selectionClick();
    _headFor(index);
  }

  void _headFor(int index) {
    setState(() => _heading = (_page - index).abs() < 0.01 ? null : index);
    widget.onSelect(index);
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.pageController.hasClients) return;
    _dragPage = _page;
    setState(() => _dragging = true);
    HapticFeedback.lightImpact();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final current = _dragPage;
    final controller = widget.pageController;
    if (current == null || !controller.hasClients) return;
    final delta = details.delta.dx / _segmentWidth * (_isRtl ? -1 : 1);
    final next = (current + delta).clamp(0.0, _count - 1.0);
    if (next.round() != current.round()) HapticFeedback.selectionClick();
    _dragPage = next;
    controller.jumpTo(next * controller.position.viewportDimension);
    // The icons lean into the drag, the more the faster it goes.
    _springTo(_lean, _leanSpring, (details.delta.dx / 30).clamp(-1.0, 1.0));
  }

  void _onDragEnd(DragEndDetails details) {
    final current = _dragPage;
    _endDrag();
    if (current == null) return;
    // A flick moves on to the next page in its direction, a slow release
    // settles on the closest one.
    final velocity =
        (details.primaryVelocity ?? 0) / _segmentWidth * (_isRtl ? -1 : 1);
    final target = velocity.abs() > 2.5
        ? (velocity > 0 ? current.ceil() : current.floor())
        : current.round();
    _headFor(target.clamp(0, _count - 1));
  }

  void _onDragCancel() {
    final current = _dragPage;
    _endDrag();
    if (current != null) _headFor(current.round());
  }

  void _endDrag() {
    _dragPage = null;
    setState(() => _dragging = false);
    _springTo(_lean, _leanSpring, 0);
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (FontAwesomeIcons.solidComments, context.lang.homeNavChats),
      (FontAwesomeIcons.camera, context.lang.homeNavCamera),
      (FontAwesomeIcons.photoFilm, context.lang.homeNavMemories),
    ];
    final drag = widget.dragEnabled;
    final trailing = widget.trailing;
    // How much of the trailing button shows: all of it on the first page,
    // none from the second on.
    final shown = trailing == null
        ? 0.0
        : Curves.easeOut.transform((1 - _page).clamp(0.0, 1.0));
    const slotWidth = HomeNavigationBar.trailingGap + _height;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          HomeNavigationBar._sidePadding,
          HomeNavigationBar.topPadding,
          HomeNavigationBar._sidePadding,
          HomeNavigationBar._bottomPadding,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final slot = slotWidth * shown;
            final width = math.min(constraints.maxWidth - slot, _maxWidth);
            final segmentWidth = (width - 2 * _inset) / _count;
            if (segmentWidth != _segmentWidth) {
              // The pill narrows while the trailing button comes in: the
              // indicator keeps its place relative to the entries.
              final scale = segmentWidth / _segmentWidth;
              if (_left != null) _left = _inset + (_left! - _inset) * scale;
              if (_right != null) {
                _right = _inset + (_right! - _inset) * scale;
              }
              _segmentWidth = segmentWidth;
            }
            final bar = Listener(
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: GestureDetector(
                onHorizontalDragStart: drag ? _onDragStart : null,
                onHorizontalDragUpdate: drag ? _onDragUpdate : null,
                onHorizontalDragEnd: drag ? _onDragEnd : null,
                onHorizontalDragCancel: drag ? _onDragCancel : null,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_press, _lean]),
                  builder: (context, _) => _buildBar(context, width, items),
                ),
              ),
            );
            return Center(
              heightFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  bar,
                  if (trailing != null && slot > 0)
                    SizedBox(
                      width: slot,
                      height: _height,
                      child: OverflowBox(
                        alignment: AlignmentDirectional.centerEnd,
                        minWidth: _height,
                        maxWidth: _height,
                        child: IgnorePointer(
                          ignoring: shown < 0.5,
                          child: Opacity(
                            opacity: shown,
                            // Never wider than the room the pill has made
                            // for it, so the two do not overlap mid-swipe.
                            child: Transform.scale(
                              scale:
                                  ((slot - HomeNavigationBar.trailingGap) /
                                          _height)
                                      .clamp(0.0, 1.0),
                              alignment: AlignmentDirectional.centerEnd,
                              child: trailing,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBar(
    BuildContext context,
    double width,
    List<(FaIconData, String)> items,
  ) {
    final colors = context.color;
    final page = _page.clamp(0.0, _count - 1.0);
    final press = _press.value;
    final pressed = press.clamp(0.0, 1.0);
    final lean = _lean.value;

    final restLeft = _inset + _visualPage * _segmentWidth;
    final left = _left ?? restLeft;
    final right = _right ?? restLeft + _segmentWidth;
    // Squeezed a little as it stretches, swollen a little while pressed.
    final stretch = ((right - left) / _segmentWidth - 1).clamp(0.0, 1.0);
    const baseHeight = _height - 2 * _inset;
    final indicatorHeight =
        baseHeight * (1 + 0.08 * press) * (1 - 0.22 * stretch);

    final fingerX = _fingerX;

    return Transform.scale(
      scale: 1 + 0.025 * press,
      child: SizedBox(
        width: width,
        height: _height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(child: FrostedBackground()),
            if (fingerX != null && pressed > 0.01)
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(_height / 2),
                    child: CustomPaint(
                      painter: FingerGlowPainter(
                        x: fingerX,
                        color: colors.primary.withAlpha(
                          (pressed * 46).round(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: left,
              width: right - left,
              top: (_height - indicatorHeight) / 2,
              height: indicatorHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primary.withAlpha(
                    (44 + 34 * pressed).round(),
                  ),
                  borderRadius: BorderRadius.circular(indicatorHeight / 2),
                  border: Border.all(
                    color: colors.primary.withAlpha((70 * pressed).round()),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(_inset),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _HomeNavigationItem(
                        icon: items[i].$1,
                        label: items[i].$2,
                        selected: i == widget.currentIndex,
                        showLabel:
                            i == (_heading ?? widget.currentIndex) &&
                            !_dragging,
                        emphasis: (1 - (page - i).abs()).clamp(0.0, 1.0),
                        pop: pressed * _proximity(i, fingerX),
                        lean: lean,
                        onTap: () => _select(i),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// How close the finger is to entry [index], 1 right on it, falling off
  /// smoothly over about one entry.
  double _proximity(int index, double? fingerX) {
    if (fingerX == null) return 0;
    final visual = _isRtl ? _count - 1 - index : index;
    final center = _inset + (visual + 0.5) * _segmentWidth;
    final distance = (fingerX - center) / _segmentWidth;
    return math.exp(-distance * distance * 2.2);
  }
}

/// A soft light under the finger at [x], across the middle of the canvas.
class FingerGlowPainter extends CustomPainter {
  FingerGlowPainter({required this.x, required this.color});

  final double x;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(x, size.height / 2);
    final radius = size.height * 1.3;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withAlpha(0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  @override
  bool shouldRepaint(FingerGlowPainter oldDelegate) =>
      oldDelegate.x != x || oldDelegate.color != color;
}

/// The pill itself: translucent over a blur of what scrolls beneath it.
/// Other floating controls use it too, so they share the bar's glass.
class FrostedBackground extends StatelessWidget {
  const FrostedBackground({
    this.radius = HomeNavigationBar.height / 2,
    super.key,
  });

  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final radius = BorderRadius.all(Radius.circular(this.radius));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        // The soft shadow that lifts the glass off the content.
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(30),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        // Grouped by the home view, see HomeViewState.build: the pill and
        // the QR code button then blur one shared backdrop.
        child: BackdropFilter.grouped(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              // More opaque in the light theme, where bright content
              // behind the pill would otherwise wash out the icons.
              color: colors.surfaceContainerHigh.withAlpha(
                Theme.of(context).brightness == Brightness.light ? 225 : 185,
              ),
              borderRadius: radius,
              border: Border.all(color: colors.onSurface.withAlpha(18)),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeNavigationItem extends StatelessWidget {
  const _HomeNavigationItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.showLabel,
    required this.emphasis,
    required this.pop,
    required this.lean,
    required this.onTap,
  });

  final FaIconData icon;
  final String label;
  final bool selected;
  final bool showLabel;

  /// How far the current page is on this entry, from 0 to 1.
  final double emphasis;

  /// How much the icon swells and lifts toward the finger, from 0 to 1.
  final double pop;

  /// Which way and how far the icon leans, from -1 to 1.
  final double lean;
  final VoidCallback onTap;

  static const Duration _labelDuration = Duration(milliseconds: 340);

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final light = Theme.of(context).brightness == Brightness.light;
    // On the pale pill of the light theme the bright primary and the muted
    // variant fade into the background, so both are deepened there.
    final iconColor = Color.lerp(
      light ? colors.onSurface : colors.onSurfaceVariant,
      selectedIconColor(context),
      Curves.easeOut.transform(emphasis),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: showLabel ? 1 : 0),
              duration: _labelDuration,
              curve: Curves.easeOutCubic,
              builder: (context, reveal, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.translate(
                    offset: Offset(0, -4 * pop),
                    child: Transform.rotate(
                      angle: 0.35 * lean * pop,
                      child: Transform.scale(
                        scale: 1 + 0.3 * pop,
                        child: FaIcon(icon, size: 19, color: iconColor),
                      ),
                    ),
                  ),
                  // The label takes its room as it appears, so the icon
                  // glides aside, and slides and fades in without being
                  // cut: whatever overhangs is still faint.
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: reveal,
                    child: Opacity(
                      opacity: Curves.easeIn.transform(reveal),
                      child: Transform.translate(
                        offset: Offset(
                          (1 - reveal) *
                              -10 *
                              (Directionality.of(context) == TextDirection.rtl
                                  ? -1
                                  : 1),
                          0,
                        ),
                        child: Transform.scale(
                          scale: 0.85 + 0.15 * reveal,
                          alignment: AlignmentDirectional.centerStart.resolve(
                            Directionality.of(context),
                          ),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 8,
                            ),
                            child: Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Colour of a selected icon in the bar. Other controls with a selected state,
/// such as the chat composer, use it too so they read the same way.
Color selectedIconColor(BuildContext context) {
  final colors = context.color;
  // On the pale pill of the light theme the bright primary fades into the
  // background, so it is deepened there.
  return Theme.of(context).brightness == Brightness.light
      ? _readableOn(colors.primary, colors.surfaceContainerHigh)
      : colors.primary;
}

/// Fill of the bar's selection pill at rest, see [selectedIconColor].
Color selectedIndicatorColor(BuildContext context) =>
    context.color.primary.withAlpha(44);

/// [color] darkened just enough to reach a contrast of 4.5:1 against
/// [background], keeping its hue, so a light accent stays recognizable but
/// can be read on a light surface.
Color _readableOn(Color color, Color background) {
  double contrast(Color c) {
    final a = c.computeLuminance();
    final b = background.computeLuminance();
    return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
  }

  var hsl = HSLColor.fromColor(color);
  while (contrast(hsl.toColor()) < 4.5 && hsl.lightness > 0.05) {
    hsl = hsl.withLightness(hsl.lightness - 0.02);
  }
  return hsl.toColor();
}

/// One action of a [HomeSelectionBar].
@immutable
class HomeSelectionAction {
  const HomeSelectionAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool destructive;

  @override
  bool operator ==(Object other) =>
      other is HomeSelectionAction &&
      other.icon == icon &&
      other.label == label &&
      other.onPressed == onPressed &&
      other.destructive == destructive;

  @override
  int get hashCode => Object.hash(icon, label, onPressed, destructive);
}

/// Takes the place of the [HomeNavigationBar] while items of a page are
/// selected: the same frosted pill, with a button that ends the selection
/// and the actions for the selected items.
class HomeSelectionBar extends StatelessWidget {
  const HomeSelectionBar({
    required this.onBack,
    required this.backLabel,
    required this.actions,
    super.key,
  });

  final VoidCallback onBack;
  final String backLabel;
  final List<HomeSelectionAction> actions;

  static const double _inset = 5;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    const height = HomeNavigationBar.height;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          HomeNavigationBar._sidePadding,
          HomeNavigationBar.topPadding,
          HomeNavigationBar._sidePadding,
          HomeNavigationBar._bottomPadding,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(
              constraints.maxWidth,
              HomeNavigationBar._maxWidth,
            );
            return Center(
              heightFactor: 1,
              child: SizedBox(
                width: width,
                height: height,
                child: Stack(
                  children: [
                    const Positioned.fill(child: FrostedBackground()),
                    Padding(
                      padding: const EdgeInsets.all(_inset),
                      child: Row(
                        children: [
                          // Tinted like the page indicator of the navigation
                          // bar, which it replaces.
                          _SelectionBarButton(
                            icon: Icons.arrow_back,
                            label: backLabel,
                            onPressed: onBack,
                            width: height - 2 * _inset + 8,
                            background: colors.primary.withAlpha(44),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            child: SizedBox(
                              width: 1,
                              height: 24,
                              child: ColoredBox(
                                color: colors.onSurface.withAlpha(30),
                              ),
                            ),
                          ),
                          for (final action in actions)
                            Expanded(
                              child: _SelectionBarButton(
                                icon: action.icon,
                                label: action.label,
                                onPressed: action.onPressed,
                                color: action.destructive ? colors.error : null,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SelectionBarButton extends StatelessWidget {
  const _SelectionBarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.width,
    this.color,
    this.background,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final double? width;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: ReactiveTapFeedback(
          onTap: () {
            HapticFeedback.selectionClick();
            onPressed();
          },
          child: SizedBox(
            width: width,
            height: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(HomeNavigationBar.height),
              ),
              child: Center(
                child: Icon(
                  icon,
                  size: 22,
                  color: color ?? colors.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A round button that floats with the home bar: [primary] for the main
/// action of a page, otherwise frosted like the bar itself.
class HomeBarButton extends StatelessWidget {
  const HomeBarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.size = HomeNavigationBar.height,
    super.key,
  });

  final FaIconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: ReactiveTapFeedback(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (primary)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(30),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                )
              else
                FrostedBackground(radius: size / 2),
              Center(
                child: FaIcon(
                  icon,
                  size: size * 0.36,
                  color: primary ? colors.onPrimary : colors.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

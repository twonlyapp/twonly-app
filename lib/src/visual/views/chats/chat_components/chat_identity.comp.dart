import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/contact_groups.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground, selectedIndicatorColor;
import 'package:twonly/src/visual/components/muted_icon.comp.dart';
import 'package:twonly/src/visual/components/spring_press.comp.dart';
import 'package:twonly/src/visual/components/verification_badge.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_header.comp.dart';

/// Where the contact overview at the top of a chat keeps room for the chat's
/// avatar and name, which [ChatIdentity] draws there.
class ChatIdentityAnchors {
  final MorphAnchorSlot avatar = MorphAnchorSlot();
  final MorphAnchorSlot name = MorphAnchorSlot();
}

/// The chat's avatar and name as one element: in the contact overview while
/// that shows at the top of the chat, and in a glass pill in the header once
/// it has scrolled away. In between it travels with the scroll, shrinking
/// from the overview into the header, and the pill forms around it.
///
/// Fills the chat's body and sits above the header. Only its avatar, name
/// and pill take touches, which open the profile.
class ChatIdentity extends StatefulWidget {
  const ChatIdentity({
    required this.group,
    required this.contacts,
    required this.muted,
    required this.anchors,
    required this.repaint,
    required this.onOpenProfile,
    this.verifyShieldKey,
    super.key,
  });

  final Group group;
  final List<Contact> contacts;
  final bool muted;
  final ChatIdentityAnchors anchors;

  /// Fires whenever the overview may have moved, such as on every scroll.
  final Listenable repaint;
  final Future<void> Function() onOpenProfile;
  final Key? verifyShieldKey;

  /// The pill's padding around the avatar, and the gap to the name.
  static const double _inset = 6;
  static const double _avatarSize = ChatHeader.controlSize - 2 * _inset;
  static const double _nameGap = 10;
  static const double _endPadding = 18;

  /// How much bigger the name is in the overview than in the header.
  static const double _overviewNameScale = 20 / 16;

  /// How far the overview's name travels while the header takes over.
  static const double _range = 110;

  @override
  State<ChatIdentity> createState() => _ChatIdentityState();
}

class _ChatIdentityState extends State<ChatIdentity>
    with SingleTickerProviderStateMixin {
  final GlobalKey _flowKey = GlobalKey();
  final ValueNotifier<double> _pillWidth = ValueNotifier(0);

  /// The press, timed like [GlassPress]: quick to give way, springing back.
  late final AnimationController _pressController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 100),
    reverseDuration: const Duration(milliseconds: 320),
  );
  late final Animation<double> _press = CurvedAnimation(
    parent: _pressController,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeOutBack.flipped,
  );

  /// A quick tap still shows the press for at least this long.
  static const _minPress = Duration(milliseconds: 110);
  Offset? _downAt;
  DateTime? _downTime;
  Timer? _release;

  @override
  void dispose() {
    _release?.cancel();
    _pressController.dispose();
    _pillWidth.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    _release?.cancel();
    _downAt = event.position;
    _downTime = DateTime.now();
    _pressController.forward();
  }

  void _onMove(PointerMoveEvent event) {
    final downAt = _downAt;
    // A drag is no tap: let go right away.
    if (downAt != null && (event.position - downAt).distance > kTouchSlop) {
      _downAt = null;
      _release?.cancel();
      _pressController.reverse();
    }
  }

  void _onUp(PointerEvent event) {
    if (_downAt == null) return;
    _downAt = null;
    final held = DateTime.now().difference(_downTime ?? DateTime.now());
    _release?.cancel();
    if (held >= _minPress) {
      _pressController.reverse();
    } else {
      _release = Timer(_minPress - held, () {
        if (mounted) _pressController.reverse();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: GestureDetector(
        // Only where a part of it is drawn.
        behavior: HitTestBehavior.deferToChild,
        onTap: widget.onOpenProfile,
        child: Flow(
          key: _flowKey,
          clipBehavior: Clip.none,
          delegate: _IdentityFlowDelegate(
            flowKey: _flowKey,
            pillWidth: _pillWidth,
            onPillWidth: (width) {
              if (mounted) _pillWidth.value = width;
            },
            textDirection: Directionality.of(context),
            anchors: widget.anchors,
            top: padding.top,
            headerExtent: ChatHeader.extentOf(context),
            press: _press,
            repaint: Listenable.merge([widget.repaint, _press]),
          ),
          children: [
            // The pill, as wide as the delegate last measured the name.
            ValueListenableBuilder<double>(
              valueListenable: _pillWidth,
              builder: (context, width, _) => SizedBox(
                width: width,
                height: ChatHeader.controlSize,
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: FrostedBackground(
                        radius: ChatHeader.controlSize / 2,
                      ),
                    ),
                    // Fills evenly while pressed, like the glass buttons.
                    Positioned.fill(
                      child: FadeTransition(
                        opacity: _pressController,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: selectedIndicatorColor(context),
                            borderRadius: BorderRadius.circular(
                              ChatHeader.controlSize / 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox.square(
              dimension: ChatIdentity._avatarSize,
              child: AvatarIcon(
                group: widget.group,
                contacts: widget.contacts,
                fontSize: ChatIdentity._avatarSize / 2,
              ),
            ),
            _buildName(widget.verifyShieldKey),
          ],
        ),
      ),
    );
  }

  Widget _buildName(Key? verifyShieldKey) {
    final group = widget.group;
    final badges = !group.isDirectChat
        ? ContactGroupBadges(groupId: group.groupId)
        : widget.contacts.isNotEmpty
        ? ContactGroupBadges(userId: widget.contacts.first.userId)
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                group.groupName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 5),
            VerificationBadgeComp(key: verifyShieldKey, group: group),
            // Slides in beside the name when the chat gets muted.
            AnimatedSize(
              duration: const Duration(milliseconds: 420),
              curve: const SpringCurve(),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: widget.muted
                    ? const Padding(
                        key: ValueKey('muted'),
                        padding: EdgeInsetsDirectional.only(start: 6),
                        child: MutedIcon(size: 12),
                      )
                    : const SizedBox.shrink(key: ValueKey('unmuted')),
              ),
            ),
            const SizedBox(width: 8),
            FlameCounterWidget(group: group),
          ],
        ),
        ?badges,
      ],
    );
  }
}

/// Places the pill, the avatar and the name, in that order, at paint time:
/// the overview's position is read in the same frame the list draws it, so
/// the two never drift apart while scrolling.
class _IdentityFlowDelegate extends FlowDelegate {
  _IdentityFlowDelegate({
    required this.flowKey,
    required this.pillWidth,
    required this.onPillWidth,
    required this.textDirection,
    required this.anchors,
    required this.top,
    required this.headerExtent,
    required this.press,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final GlobalKey flowKey;

  /// The pill's current width. It is measured here around the name and
  /// handed back through [onPillWidth], for the pill to size itself.
  final ValueListenable<double> pillWidth;
  final ValueChanged<double> onPillWidth;
  final TextDirection textDirection;
  final ChatIdentityAnchors anchors;
  final double top;
  final double headerExtent;

  /// The finger's press, from 0 at rest to 1, shrinking all three parts
  /// together.
  final Animation<double> press;

  /// How much smaller it gets while pressed, like the glass buttons.
  static const double _pressShrink = 0.1;

  /// Room the two header buttons and their gaps take on either side.
  static const double _sides = 2 * (ChatHeader.controlSize + 16);

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    final width = (constraints.maxWidth - _sides).clamp(0.0, double.infinity);
    return switch (i) {
      0 => const BoxConstraints(),
      1 => const BoxConstraints(),
      _ => BoxConstraints(
        maxWidth:
            (width -
                    ChatIdentity._inset -
                    ChatIdentity._avatarSize -
                    ChatIdentity._nameGap -
                    ChatIdentity._endPadding)
                .clamp(0.0, double.infinity),
      ),
    };
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final nameSize = context.getChildSize(2)!;
    final pillSize = Size(
      ChatIdentity._inset +
          ChatIdentity._avatarSize +
          ChatIdentity._nameGap +
          nameSize.width +
          ChatIdentity._endPadding,
      ChatHeader.controlSize,
    );
    if (pillSize.width != pillWidth.value) {
      // Not while painting: the pill rebuilds for it.
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => onPillWidth(pillSize.width),
      );
    }
    final rtl = textDirection == TextDirection.rtl;
    // In the header: centered between its two buttons.
    final pill = Rect.fromLTWH(
      (context.size.width - pillSize.width) / 2,
      top + 8,
      pillSize.width,
      pillSize.height,
    );
    final headerAvatar = Rect.fromLTWH(
      rtl
          ? pill.right - ChatIdentity._inset - ChatIdentity._avatarSize
          : pill.left + ChatIdentity._inset,
      pill.top + ChatIdentity._inset,
      ChatIdentity._avatarSize,
      ChatIdentity._avatarSize,
    );
    final headerName = Offset(
      rtl
          ? headerAvatar.left - ChatIdentity._nameGap - nameSize.width / 2
          : headerAvatar.right + ChatIdentity._nameGap + nameSize.width / 2,
      pill.center.dy,
    );

    // In the overview, if it is on screen.
    final flow = flowKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = flow != null && flow.attached
        ? flow.localToGlobal(Offset.zero)
        : Offset.zero;
    final avatarSpot = anchors.avatar.rectFrom(origin);
    final nameSpot = anchors.name.rectFrom(origin);
    final progress = avatarSpot == null || nameSpot == null
        ? 1.0
        : ((headerExtent + ChatIdentity._range - nameSpot.bottom) /
                  ChatIdentity._range)
              .clamp(0.0, 1.0);
    final t = Curves.easeInOut.transform(progress);

    // Pressed, everything shrinks around the middle of what is drawn: the
    // pill in the header, the avatar and name in the overview.
    final overviewCenter = avatarSpot == null || nameSpot == null
        ? pill.center
        : avatarSpot.expandToInclude(nameSpot).center;
    final pivot = Offset.lerp(overviewCenter, pill.center, t)!;
    final pressScale = 1 - _pressShrink * press.value;
    Matrix4 pressed(Matrix4 transform) =>
        Matrix4.translationValues(pivot.dx, pivot.dy, 0)
          ..scaleByDouble(pressScale, pressScale, 1, 1)
          ..translateByDouble(-pivot.dx, -pivot.dy, 0, 1)
          ..multiply(transform);

    // The pill forms around the avatar and name as they arrive. Left out
    // entirely while invisible, so it takes no touches there.
    if (t > 0.01) {
      final scale = 0.85 + 0.15 * t;
      context.paintChild(
        0,
        opacity: t,
        transform: pressed(
          Matrix4.translationValues(pill.center.dx, pill.center.dy, 0)
            ..scaleByDouble(scale, scale, 1, 1)
            ..translateByDouble(-pill.width / 2, -pill.height / 2, 0, 1),
        ),
      );
    }

    final avatar = avatarSpot == null
        ? headerAvatar
        : Rect.lerp(avatarSpot, headerAvatar, t)!;
    final avatarScale = avatar.width / ChatIdentity._avatarSize;
    context.paintChild(
      1,
      transform: pressed(
        Matrix4.translationValues(avatar.left, avatar.top, 0)
          ..scaleByDouble(avatarScale, avatarScale, 1, 1),
      ),
    );

    final nameCenter = nameSpot == null
        ? headerName
        : Offset.lerp(nameSpot.center, headerName, t)!;
    final nameScale = nameSpot == null
        ? 1.0
        : ChatIdentity._overviewNameScale +
              (1 - ChatIdentity._overviewNameScale) * t;
    context.paintChild(
      2,
      transform: pressed(
        Matrix4.translationValues(nameCenter.dx, nameCenter.dy, 0)
          ..scaleByDouble(nameScale, nameScale, 1, 1)
          ..translateByDouble(-nameSize.width / 2, -nameSize.height / 2, 0, 1),
      ),
    );
  }

  @override
  bool shouldRepaint(_IdentityFlowDelegate oldDelegate) => true;

  @override
  bool shouldRelayout(_IdentityFlowDelegate oldDelegate) => false;
}

/// Holds the render box of the [MorphAnchor] that last attached to it.
class MorphAnchorSlot {
  RenderBox? _box;

  /// The anchor's rectangle relative to [origin], a point in global
  /// coordinates, or null while it is not on screen.
  Rect? rectFrom(Offset origin) {
    final box = _box;
    if (box == null || !box.attached || !box.hasSize) return null;
    // A list keeps an item alive off screen without laying it out, so its
    // last position is stale.
    for (RenderObject? node = box; node != null; node = node.parent) {
      final data = node.parentData;
      if (data is SliverMultiBoxAdaptorParentData && data.keptAlive) {
        return null;
      }
    }
    return (box.localToGlobal(Offset.zero) - origin) & box.size;
  }
}

/// Marks a spot for [ChatIdentity] to draw into. Without a GlobalKey, so the
/// list may build its item twice while it changes position.
class MorphAnchor extends SingleChildRenderObjectWidget {
  const MorphAnchor({required this.slot, super.child, super.key});

  final MorphAnchorSlot slot;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMorphAnchor(slot);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMorphAnchor renderObject,
  ) {
    renderObject.slot = slot;
  }
}

class RenderMorphAnchor extends RenderProxyBox {
  RenderMorphAnchor(this._slot);

  MorphAnchorSlot _slot;
  set slot(MorphAnchorSlot value) {
    if (identical(value, _slot)) return;
    if (_slot._box == this) _slot._box = null;
    _slot = value;
    if (attached) _slot._box = this;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _slot._box = this;
  }

  @override
  void detach() {
    if (_slot._box == this) _slot._box = null;
    super.detach();
  }
}

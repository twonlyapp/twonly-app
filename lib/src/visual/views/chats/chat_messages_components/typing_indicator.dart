import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:clock/clock.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages.view.dart';

/// How often a composing user re-announces that it is typing.
///
/// Keep presence traffic modest while still making the indicator feel live.
const typingIndicatorInterval = Duration(seconds: 4);

/// How long a received typing announcement counts for. Comfortably longer than
/// the send cadence so a single delayed message does not blink the indicator
/// off between announcements.
const typingIndicatorLifetime = Duration(seconds: 9);

/// How often an open chat announces itself. This heartbeat runs for as long as
/// the conversation is on screen rather than only while someone types, so it is
/// the heavier of the two.
const chatOpenPingInterval = Duration(seconds: 6);

/// How long a received chat-open announcement counts for.
const chatOpenLifetime = Duration(seconds: 14);

bool isTyping(GroupMember member) {
  return member.lastTypeIndicator != null &&
      clock.now().difference(member.lastTypeIndicator!) <=
          typingIndicatorLifetime;
}

/// Whether the member's live typing announcement is a voice message being
/// recorded rather than text being typed.
bool isRecordingAudio(GroupMember member) {
  return member.recordingAudio && isTyping(member);
}

bool hasChatOpen(GroupMember member) {
  return member.lastChatOpened != null &&
      clock.now().difference(member.lastChatOpened!) <= chatOpenLifetime;
}

class TypingIndicator extends StatefulWidget {
  const TypingIndicator({required this.group, this.onGrown, super.key});

  final Group group;

  /// Called once the indicator has grown, for example when someone opens
  /// the chat, so the chat can bring it into view.
  final VoidCallback? onGrown;

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator> {
  List<GroupMember> _groupMembers = [];

  StreamSubscription<List<(Contact, GroupMember)>>? membersSub;
  Timer? _periodicUpdate;
  double _wasShownOnce = 0;

  @override
  void initState() {
    super.initState();

    _periodicUpdate = Timer.periodic(const Duration(seconds: 1), (_) {
      filterOpenUsers(_groupMembers);
    });

    final membersStream = watchRustDatabase(
      (control) => rust_groups
          .watchGroupContacts(
            input: db_groups.GroupMembersQuery(
              groupId: widget.group.groupId,
            ),
            control: control,
          )
          .map(joinedGroupContacts),
    );
    membersSub = membersStream.listen((update) {
      filterOpenUsers(update.map((m) => m.$2).toList());
    });
  }

  void filterOpenUsers(List<GroupMember> input) {
    if (mounted) {
      setState(() {
        _groupMembers = input.where(hasChatOpen).toList();
      });
    }
  }

  @override
  void dispose() {
    membersSub?.cancel();
    _periodicUpdate?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Once shown, the indicator keeps its space when it goes, so the
    // messages above it do not jump down. It grows and shrinks smoothly,
    // instead of pushing the messages up in one jump.
    final height = _groupMembers.isEmpty
        ? _wasShownOnce
        : (widget.group.isDirectChat ? 20 : 24) *
              _groupMembers.length.toDouble();
    if (height > _wasShownOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onGrown?.call();
      });
    }
    _wasShownOnce = height;

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        height: height,
        child: _groupMembers.isEmpty ? null : _members(context),
      ),
    );
  }

  Widget _members(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _groupMembers
              .map(
                (member) => Padding(
                  key: Key('typing_indicator_${member.contactId}'),
                  padding: const EdgeInsets.only(right: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.group.isDirectChat)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            onTap: () => context.push(
                              Routes.profileContact(member.contactId),
                            ),
                            child: AvatarIcon(
                              contactId: member.contactId,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: getMessageColor(context, true),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: AnimatedTypingDots(
                          isTyping: isTyping(member),
                          isRecordingAudio: isRecordingAudio(member),
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}

/// Three dots that bounce while someone types. While they record a voice
/// message instead, the dots stretch into level bars that grow up and down.
class AnimatedTypingDots extends StatefulWidget {
  const AnimatedTypingDots({
    required this.isTyping,
    this.isRecordingAudio = false,
    super.key,
  });

  final bool isTyping;
  final bool isRecordingAudio;

  @override
  State<AnimatedTypingDots> createState() => _AnimatedTypingDotsState();
}

class _AnimatedTypingDotsState extends State<AnimatedTypingDots>
    with TickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<Animation<double>> _animations;

  /// 0 shows dots, 1 shows level bars. Animated, so switching between typing
  /// and recording morphs instead of jumping.
  late final AnimationController _morph;

  /// One loop per bar, each with its own length, so the bars drift in and out
  /// of step instead of moving as one wave.
  late final List<AnimationController> _barControllers;
  late final List<Animation<double>> _bars;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1000),
      vsync: this,
    )..repeat();

    _morph = AnimationController(
      duration: const Duration(milliseconds: 250),
      value: widget.isRecordingAudio ? 1 : 0,
      vsync: this,
    );

    _barControllers = [
      for (final period in _barPeriods)
        AnimationController(
          // Up in one half of the period, back down in the other.
          duration: period ~/ 2,
          vsync: this,
        )..repeat(reverse: true),
    ];
    _bars = [
      for (final controller in _barControllers)
        CurvedAnimation(parent: controller, curve: Curves.easeInOut),
    ];

    _animations = List.generate(3, (index) {
      final start = index * 0.2;
      final end = start + 0.6;

      return TweenSequence<double>([
        // First half: Animate from 0.5 to 1.0
        TweenSequenceItem(
          tween: Tween<double>(
            begin: 0.5,
            end: 1,
          ).chain(CurveTween(curve: Curves.easeInOut)),
          weight: 50,
        ),
        // Second half: Animate back from 1.0 to 0.5
        TweenSequenceItem(
          tween: Tween<double>(
            begin: 1,
            end: 0.5,
          ).chain(CurveTween(curve: Curves.easeInOut)),
          weight: 50,
        ),
      ]).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Interval(start, end),
        ),
      );
    });
  }

  @override
  void didUpdateWidget(AnimatedTypingDots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRecordingAudio != widget.isRecordingAudio) {
      if (widget.isRecordingAudio) {
        _morph.forward();
      } else {
        _morph.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _morph.dispose();
    for (final controller in _barControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        3,
        (index) => _AnimatedDot(
          index: index,
          isTyping: widget.isTyping,
          animation: _animations[index],
          bar: _bars[index],
          morph: _morph,
        ),
      ),
    );
  }
}

/// Size of a dot, and the slot every dot or bar is laid out in, so the bubble
/// keeps its size whichever of the two it shows.
const _dotSize = 8.0;

/// How tall each bar gets at its peak; the middle one reaches furthest. At its
/// lowest a bar is just the round dot again.
const _barMaxHeights = [13.0, 16.0, 14.0];

/// How long one rise and fall of each bar takes.
const _barPeriods = [
  Duration(milliseconds: 800),
  Duration(milliseconds: 1300),
  Duration(milliseconds: 1100),
];

class _AnimatedDot extends AnimatedWidget {
  _AnimatedDot({
    required this.index,
    required this.isTyping,
    required this.animation,
    required this.bar,
    required this.morph,
  }) : super(listenable: Listenable.merge([animation, bar, morph]));

  final int index;
  final bool isTyping;
  final Animation<double> animation;
  final Animation<double> bar;
  final Animation<double> morph;

  @override
  Widget build(BuildContext context) {
    final m = Curves.easeInOut.transform(morph.value);

    final dotOpacity = isTyping ? animation.value : 0.5;
    final dotScale = isTyping ? 1 + (0.5 * animation.value) : 1.0;

    // Stretches between the dot and its full height, a little fainter while
    // low.
    final barHeight = lerpDouble(_dotSize, _barMaxHeights[index], bar.value)!;
    final barOpacity = 0.75 + 0.25 * bar.value;

    final height = lerpDouble(_dotSize, barHeight, m)!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: SizedBox.square(
        dimension: _dotSize,
        // The bars grow past the dot's slot, evenly up and down, without
        // resizing the bubble around them.
        child: OverflowBox(
          maxHeight: double.infinity,
          child: Opacity(
            opacity: lerpDouble(dotOpacity, barOpacity, m)!,
            child: Transform.scale(
              scale: lerpDouble(dotScale, 1, m),
              child: Container(
                width: _dotSize,
                height: height,
                decoration: BoxDecoration(
                  color: context.appColor(AppColor.onChatBubbleReceived),
                  // The dot only stretches; its round ends never change.
                  borderRadius: BorderRadius.circular(_dotSize / 2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

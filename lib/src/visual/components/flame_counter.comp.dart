import 'dart:async';

import 'package:clock/clock.dart';
import 'package:lottie/lottie.dart' show RenderCache;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge.dart' show FlameState;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';

class FlameCounterWidget extends StatefulWidget {
  const FlameCounterWidget({
    this.groupId,
    this.contactId,
    this.group,
    this.state,
    this.prefix = false,
    this.animate = true,
    super.key,
  });
  final String? groupId;
  final int? contactId;
  final Group? group;

  /// A parent snapshot avoids one native watch for each chat-list row.
  final FlameState? state;
  final bool prefix;

  /// A still icon, for screens that show many at once: every running
  /// animation redraws the whole screen on each frame, which made the share
  /// list stutter with many streaks.
  final bool animate;

  @override
  State<FlameCounterWidget> createState() => _FlameCounterWidgetState();
}

const defaultStreakEmoji = '🔥';

/// How streaks look, as picked under Settings > Chats > Flames.
@immutable
class StreakIconStyle {
  const StreakIconStyle({
    this.emoji = defaultStreakEmoji,
    this.animate = true,
  });

  /// The style the user picked, or the default before an account exists.
  /// A picked icon needs a plan with it: after a downgrade streaks show the
  /// default again, and the pick comes back with the plan.
  factory StreakIconStyle.current() {
    if (!_hasUserService || !userService.isUserCreated) {
      return const StreakIconStyle();
    }
    final user = userService.currentUser;
    final emoji = user.streakEmoji;
    return StreakIconStyle(
      emoji: emoji != null && emoji.isNotEmpty && canPickStreakIcon()
          ? emoji
          : defaultStreakEmoji,
      animate: user.animateStreakIcon,
    );
  }

  final String emoji;
  final bool animate;

  @override
  bool operator ==(Object other) =>
      other is StreakIconStyle &&
      other.emoji == emoji &&
      other.animate == animate;

  @override
  int get hashCode => Object.hash(emoji, animate);
}

/// Whether the user's plan lets them pick their own streak icon.
bool canPickStreakIcon() => isUserAllowed(
  planFromString(userService.currentUser.subscriptionPlan),
  PremiumFeatures.StreakIcon,
);

/// Screens shown before the services start, and tests, have no user.
bool get _hasUserService => locator.isRegistered<UserService>();

/// Builds with the user's [StreakIconStyle], and again when it changes:
/// counters already on screen, such as the chat list kept alive behind the
/// settings, switch at once.
class StreakIconStyleBuilder extends StatefulWidget {
  const StreakIconStyleBuilder({required this.builder, super.key});

  final Widget Function(BuildContext context, StreakIconStyle style) builder;

  @override
  State<StreakIconStyleBuilder> createState() => _StreakIconStyleBuilderState();
}

class _StreakIconStyleBuilderState extends State<StreakIconStyleBuilder> {
  StreakIconStyle _style = StreakIconStyle.current();
  StreamSubscription<void>? _subscription;

  @override
  void initState() {
    super.initState();
    if (!_hasUserService) return;
    _subscription = userService.onUserUpdated.listen((_) {
      final style = StreakIconStyle.current();
      // Other settings change far more often: only this one rebuilds.
      if (mounted && style != _style) setState(() => _style = style);
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _style);
}

/// The user's streak icon on its own, for places that stand for streaks
/// without a counter, such as restoring lost flames.
class StreakIcon extends StatelessWidget {
  const StreakIcon({this.animate = true, super.key});

  /// Off shows it still whatever the user picked, for a mere preview.
  final bool animate;

  @override
  Widget build(BuildContext context) {
    return StreakIconStyleBuilder(
      builder: (context, style) =>
          streakEmojiWidget(style.emoji, animate: animate && style.animate),
    );
  }
}

/// An emoji for streaks, scaled to the space it gets: animated when it
/// should move and there is an animation for it, otherwise as text. Still,
/// it is text too: the first frame of some animations is empty.
Widget streakEmojiWidget(
  String emoji, {
  bool animate = true,
  RenderCache renderCache = RenderCache.drawingCommands,
}) {
  if (!EmojiAnimationComp.animatedIcons.containsKey(emoji)) {
    return FittedBox(child: EmojiAnimationComp(emoji: emoji));
  }
  if (!animate) {
    return FittedBox(child: Text(emoji, style: const TextStyle(fontSize: 60)));
  }
  return EmojiAnimationComp(emoji: emoji, renderCache: renderCache);
}

const _defaultVacationIcon = '🏕️';

/// The icon a vacation announced, or the default when it is nothing an emoji
/// widget can show. Peers on newer releases may pick icons this one does not
/// know; those still show as plain emoji.
String vacationIconOrDefault(String? icon) =>
    icon != null && icon.isNotEmpty && EmojiAnimationComp.supported(icon)
    ? icon
    : _defaultVacationIcon;

const emptyFlameState = FlameState(
  counter: 0,
  isExpiring: false,
  isBestFriend: false,
);

class _FlameCounterWidgetState extends State<FlameCounterWidget>
    with WidgetsBindingObserver {
  FlameState _state = emptyFlameState;
  StreamSubscription<FlameState>? _subscription;
  Timer? _dayRefresh;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_subscribe());
  }

  @override
  void didUpdateWidget(FlameCounterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.group?.groupId != oldWidget.group?.groupId ||
        widget.groupId != oldWidget.groupId ||
        widget.contactId != oldWidget.contactId ||
        (widget.state == null) != (oldWidget.state == null)) {
      _state = emptyFlameState;
      unawaited(_subscribe());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.state == null) {
      unawaited(_subscribe());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    unawaited(_subscription?.cancel());
    _dayRefresh?.cancel();
    super.dispose();
  }

  Future<void> _subscribe() async {
    final generation = ++_generation;
    _dayRefresh?.cancel();
    final previous = _subscription;
    _subscription = null;
    unawaited(previous?.cancel());
    if (!mounted || generation != _generation || widget.state != null) return;

    var groupId = widget.group?.groupId ?? widget.groupId;
    if (groupId == null && widget.contactId != null) {
      final groups = await rust_groups.listGroups(
        input: db_groups.GroupQuery(
          filter: db_groups.GroupFilter.directContact,
          contactId: widget.contactId,
        ),
        transaction: currentDatabaseSession(),
      );
      groupId = groups.firstOrNull?.groupId;
    }
    if (!mounted || generation != _generation || groupId == null) return;
    final watchedGroupId = groupId;
    _subscription =
        watchRustDatabase(
          (control) => rust_groups.watchGroupFlame(
            group: watchedGroupId,
            control: control,
          ),
        ).listen((value) {
          if (mounted && generation == _generation) _apply(value);
        });
    final now = clock.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _dayRefresh = Timer(
      tomorrow.difference(now),
      () => unawaited(_subscribe()),
    );
  }

  void _apply(FlameState state) {
    if (!mounted || state == _state) return;
    setState(() => _state = state);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state ?? _state;
    if (state.counter < 1) return Container();
    return StreakIconStyleBuilder(
      builder: (context, style) => _buildCounter(state, style),
    );
  }

  Widget _buildCounter(FlameState state, StreakIconStyle style) {
    final flameCounter = state.counter;
    final animate = widget.animate && style.animate;

    // The picked icon stands for an ordinary streak. The best friend, the
    // milestones and a vacation keep their own icons, which say more.
    var flameEmoji = style.emoji;

    if (state.isBestFriend) flameEmoji = '❤️‍🔥';
    if (flameCounter == 100) flameEmoji = '💯';

    if (flameCounter >= 365 && flameCounter % 365 == 0) {
      flameEmoji = '🎂';
    }

    // A frozen streak shows the vacation instead, with its number: 💯 alone
    // would hide what is frozen.
    final onVacation = state.vacationIcon != null;
    if (onVacation) flameEmoji = vacationIconOrDefault(state.vacationIcon);

    return Row(
      children: [
        if (widget.prefix) const SizedBox(width: 5),
        if (widget.prefix) const Text('•'),
        if (widget.prefix) const SizedBox(width: 5),
        if (flameCounter != 100 || onVacation)
          Text(
            flameCounter.toString(),
            style: const TextStyle(fontSize: 13),
          ),
        // Rasterized: the chat list shows one of these per row, and the
        // animations are drawn from 1024 px vectors down to this size.
        SizedBox(
          height: 15,
          child: streakEmojiWidget(
            flameEmoji,
            animate: animate,
            renderCache: RenderCache.raster,
          ),
        ),
        if (state.isExpiring)
          SizedBox(
            height: 11,
            child: EmojiAnimationComp(
              emoji: '⌛',
              repeat: false,
              renderCache: RenderCache.raster,
              // Where the animation would come to rest.
              stillAt: animate ? null : 1,
            ),
          ),
      ],
    );
  }
}

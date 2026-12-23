import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/live_location.service.dart';
import 'package:twonly/src/services/location_metadata.service.dart';
import 'package:twonly/src/services/navigation.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/location_enabled.dialog.dart';
import 'package:twonly/src/visual/components/location_map.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// A fix older than this no longer counts as live.
const _staleAfter = Duration(minutes: 2);

/// Cards and map buttons share this radius family: round buttons, one card.
const _cardRadius = 24.0;

class LiveLocationMapView extends StatefulWidget {
  const LiveLocationMapView({required this.message, super.key});
  final StoredMessage message;
  @override
  State<LiveLocationMapView> createState() => _LiveLocationMapViewState();
}

class _LiveLocationMapViewState extends State<LiveLocationMapView> {
  late final Stream<StoredMessage?> _message = watchRustDatabase(
    (control) => rust_messages.watchMessages(
      input: db_messages.MessageQuery(
        filter: db_messages.MessageFilter.ids,
        ids: {widget.message.messageId}.toList(),
        nowMs: clock.now().millisecondsSinceEpoch,
      ),
      control: control,
    ),
  ).map((rows) => rows.isEmpty ? null : rows.single);
  late final Stream<Contact?>? _sender = widget.message.senderId == null
      ? null
      : watchRustDatabase(
          (control) => rust_contacts.watchContacts(
            input: ContactQuery(
              filter: ContactFilter.ids,
              ids: Int64List.fromList([widget.message.senderId!]),
            ),
            control: control,
          ),
        ).map((rows) => rows.isEmpty ? null : rows.first);
  Timer? _timer;
  bool _stopping = false;
  bool _showMyLocation = false;
  bool _following = true;
  LatLng? _myPosition;
  MapLibreMapController? _map;

  @override
  void initState() {
    super.initState();
    // Keeps "updated 12 s ago" current between updates.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
    // Never asks: the own position only appears once permission exists.
    unawaited(
      LocationMetadataService.hasPrecisePermission().then((granted) {
        if (mounted && granted) setState(() => _showMyLocation = true);
      }),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onMyLocation(LatLng position) {
    final previous = _myPosition;
    // The distance line only needs about ten meters of precision.
    if (previous != null && _distanceMeters(previous, position) < 10) return;
    setState(() => _myPosition = position);
  }

  /// Shows the own position, or returns to the shared one.
  Future<void> _toggleCamera() async {
    if (!_following) {
      setState(() => _following = true);
      return;
    }
    if (!await ensureLocationEnabled(context) || !mounted) return;
    if (!_showMyLocation) {
      if (!await LocationMetadataService.requestPrecisePermission()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.lang.liveLocationOwnUnavailable)),
          );
        }
        return;
      }
      if (!mounted) return;
      setState(() => _showMyLocation = true);
    }
    setState(() => _following = false);
    // The location component needs a moment for its first fix.
    for (var attempt = 0; attempt < 10 && mounted; attempt++) {
      final map = _map;
      final own = map == null || map.isDisposed
          ? null
          : await map.requestMyLocationLatLng();
      if (!mounted || _following) return;
      if (own != null) {
        await map!.animateCamera(CameraUpdate.newLatLng(own));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> _stop(String session) async {
    setState(() => _stopping = true);
    try {
      await LiveLocationService.stopInChat(session, widget.message.groupId);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.lang.liveLocationStopFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark,
    child: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          StreamBuilder<StoredMessage?>(
            stream: _message,
            initialData: widget.message,
            builder: _buildContent,
          ),
          const _MapBackButton(),
        ],
      ),
    ),
  );

  Widget _buildContent(
    BuildContext context,
    AsyncSnapshot<StoredMessage?> snapshot,
  ) {
    final message = snapshot.data;
    final location = message == null || message.isDeletedFromSender
        ? null
        : LiveLocationService.decode(message.additionalMessageData);
    if (location == null) {
      return Center(child: Text(context.lang.liveLocationEnded));
    }
    final now = clock.now();
    final ended =
        location.stopped ||
        now.millisecondsSinceEpoch >= location.expiresAtMs.toInt();
    final fromOther = message!.senderId != null;
    final hasPoint = location.hasLatitude();
    final trail = [
      for (final point in location.history)
        if (point.latitude.isFinite &&
            point.longitude.isFinite &&
            point.latitude.abs() <= 90 &&
            point.longitude.abs() <= 180)
          LatLng(point.latitude, point.longitude),
    ];

    final Widget? action;
    if (fromOther && hasPoint) {
      action = MyButton(
        variant: MyButtonVariant.primaryMiddle,
        onPressed: () => _navigate(
          context,
          location.latitude,
          location.longitude,
        ),
        child: Text(context.lang.navigateTo),
      );
    } else if (!fromOther && !ended) {
      action = MyButton(
        variant: MyButtonVariant.errorMiddle,
        onPressed: _stopping ? null : () => _stop(location.sessionId),
        child: Text(context.lang.liveLocationStop),
      );
    } else {
      action = null;
    }

    final distance = fromOther && hasPoint && _myPosition != null
        ? context.lang.liveLocationDistance(
            _formatDistance(
              _distanceMeters(
                _myPosition!,
                LatLng(location.latitude, location.longitude),
              ),
            ),
          )
        : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (hasPoint)
          LocationMap(
            latitude: location.latitude,
            longitude: location.longitude,
            interactive: true,
            trail: trail,
            showMyLocation: _showMyLocation,
            followPoint: _following,
            onUserGesture: () {
              if (_following) setState(() => _following = false);
            },
            onMapCreated: (map) => _map = map,
            onMyLocation: _onMyLocation,
          )
        else
          Center(
            child: Text(
              ended
                  ? context.lang.liveLocationEnded
                  : context.lang.liveLocationWaiting,
            ),
          ),
        _BottomPanel(
          buttons: [
            if (hasPoint)
              _MapIconButton(
                icon: _following
                    ? MyIcons.myLocation
                    : MyIcons.personPinCircleOutlined,
                tooltip: _following
                    ? context.lang.liveLocationShowOwn
                    : context.lang.liveLocationFollow,
                onPressed: _toggleCamera,
              ),
          ],
          card: _LocationCard(
            leading: fromOther
                ? AvatarIcon(contactId: message.senderId)
                : const AvatarIcon(myAvatar: true),
            title: fromOther
                ? StreamBuilder<Contact?>(
                    stream: _sender,
                    builder: (context, snapshot) => Text(
                      snapshot.data == null
                          ? context.lang.liveLocationTitle
                          : getContactDisplayName(snapshot.data!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                : Text(context.lang.liveLocationYours),
            status: _LiveStatus(location: location, ended: ended, now: now),
            details: [
              if (!ended && hasPoint)
                _sharingUntil(context, location.expiresAtMs.toInt(), now),
              ?distance,
            ],
            action: action,
          ),
        ),
      ],
    );
  }

  String _sharingUntil(BuildContext context, int expiresAtMs, DateTime now) {
    final end = DateTime.fromMillisecondsSinceEpoch(expiresAtMs);
    final left = end.difference(now);
    final minutes = math.max(1, (left.inSeconds / 60).ceil());
    final remaining = minutes < 60
        ? context.lang.liveLocationMinutes(minutes)
        : minutes % 60 == 0
        ? context.lang.liveLocationHours(minutes ~/ 60)
        : context.lang.liveLocationHoursMinutes(minutes ~/ 60, minutes % 60);
    return context.lang.liveLocationUntil(
      TimeOfDay.fromDateTime(end).format(context),
      remaining,
    );
  }
}

Future<void> _navigate(
  BuildContext context,
  double latitude,
  double longitude,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final unavailable = context.lang.navigationAppUnavailable;
  if (await NavigationService.openNavigation(latitude, longitude)) return;
  messenger.showSnackBar(SnackBar(content: Text(unavailable)));
}

double _distanceMeters(LatLng a, LatLng b) {
  double rad(double degrees) => degrees * math.pi / 180;
  final dLat = rad(b.latitude - a.latitude);
  final dLon = rad(b.longitude - a.longitude);
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.latitude)) *
          math.cos(rad(b.latitude)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * 6371000 * math.asin(math.min(1, math.sqrt(h)));
}

String _formatDistance(double meters) {
  if (meters < 1000) return '${(meters / 10).round() * 10} m';
  final km = meters / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
}

/// "● Live · updated 12 s ago", or the ended state with the last time.
class _LiveStatus extends StatelessWidget {
  const _LiveStatus({
    required this.location,
    required this.ended,
    required this.now,
  });

  final LiveLocationData location;
  final bool ended;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final fix = location.hasFixTimestampMs()
        ? DateTime.fromMillisecondsSinceEpoch(location.fixTimestampMs.toInt())
        : null;
    final age = fix == null ? null : now.difference(fix);
    final live = !ended && age != null && age < _staleAfter;
    final String text;
    if (ended) {
      text = fix == null
          ? context.lang.liveLocationEnded
          : [
              context.lang.liveLocationEnded,
              context.lang.liveLocationLastUpdate(
                TimeOfDay.fromDateTime(fix).format(context),
              ),
            ].join(' · ');
    } else if (fix == null || age == null) {
      text = context.lang.liveLocationWaiting;
    } else {
      final updated = age.inSeconds < 10
          ? context.lang.liveLocationUpdatedJustNow
          : age.inSeconds < 60
          ? context.lang.liveLocationUpdatedSecondsAgo(age.inSeconds)
          : age.inMinutes < 60
          ? context.lang.liveLocationUpdatedMinutesAgo(age.inMinutes)
          : context.lang.liveLocationUpdatedAt(
              TimeOfDay.fromDateTime(fix).format(context),
            );
      text = '${context.lang.liveLocationLive} · $updated';
    }
    return Row(
      children: [
        _LiveDot(active: live),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: live ? null : context.color.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// Pulses while fresh fixes arrive, grey once stale or ended.
class _LiveDot extends StatefulWidget {
  const _LiveDot({required this.active});

  final bool active;

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _LiveDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final animate = widget.active && !MediaQuery.of(context).disableAnimations;
    if (animate && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!animate) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.active
        ? const Color(0xFF3CBF82)
        : context.color.outline;
    return SizedBox.square(
      dimension: 16,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Stack(
          alignment: Alignment.center,
          children: [
            if (widget.active)
              Container(
                width: 8 + 8 * _pulse.value,
                height: 8 + 8 * _pulse.value,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.4 * (1 - _pulse.value)),
                ),
              ),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Map buttons stacked on the right, above one card across the bottom.
class _BottomPanel extends StatelessWidget {
  const _BottomPanel({required this.buttons, required this.card});

  final List<Widget> buttons;
  final Widget card;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final button in buttons) ...[
                Align(alignment: Alignment.centerRight, child: button),
                const SizedBox(height: 12),
              ],
              card,
            ],
          ),
        ),
      ),
    ),
  );
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({
    required this.status,
    this.leading,
    this.title,
    this.details = const [],
    this.action,
  });

  final Widget? leading;
  final Widget? title;
  final Widget status;
  final List<String> details;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading;
    final title = this.title;
    final action = this.action;
    final secondary = TextStyle(
      fontSize: 13,
      color: context.color.onSurfaceVariant,
    );
    return _Floating(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
      ),
      color: context.color.surface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (leading != null) ...[leading, const SizedBox(width: 12)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null)
                        DefaultTextStyle.merge(
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                          child: title,
                        ),
                      const SizedBox(height: 2),
                      status,
                    ],
                  ),
                ),
              ],
            ),
            if (details.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(details.join(' · '), style: secondary),
            ],
            if (action != null) ...[const SizedBox(height: 14), action],
          ],
        ),
      ),
    );
  }
}

/// A map overlay whose shadow spreads evenly around it. Material elevation
/// always offsets the shadow downward.
class _Floating extends StatelessWidget {
  const _Floating({required this.shape, required this.child, this.color});

  final ShapeBorder shape;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      shape: shape,
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.2),
          blurRadius: 12,
        ),
      ],
    ),
    child: Material(
      color: color,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}

/// Where a photo sent with the location filter was taken.
class PhotoLocationMapView extends StatelessWidget {
  const PhotoLocationMapView({
    required this.latitude,
    required this.longitude,
    this.fixTimestampMs,
    super.key,
  });

  final double latitude;
  final double longitude;
  final int? fixTimestampMs;

  @override
  Widget build(BuildContext context) {
    final fixTimestampMs = this.fixTimestampMs;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            LocationMap(
              latitude: latitude,
              longitude: longitude,
              interactive: true,
            ),
            _BottomPanel(
              buttons: const [],
              card: _LocationCard(
                status: Text(
                  fixTimestampMs != null && fixTimestampMs > 0
                      ? context.lang.photoLocationTakenAt(
                          TimeOfDay.fromDateTime(
                            DateTime.fromMillisecondsSinceEpoch(
                              fixTimestampMs,
                            ),
                          ).format(context),
                        )
                      : '${latitude.toStringAsFixed(5)}, '
                            '${longitude.toStringAsFixed(5)}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                action: MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  onPressed: () => _navigate(context, latitude, longitude),
                  child: Text(context.lang.navigateTo),
                ),
              ),
            ),
            const _MapBackButton(),
          ],
        ),
      ),
    );
  }
}

class _MapIconButton extends StatelessWidget {
  const _MapIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final MyIcons icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _Floating(
    shape: const CircleBorder(),
    color: context.color.surface,
    child: SizedBox.square(
      dimension: 44,
      child: IconButton(
        icon: MyIcon(icon, size: 22),
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        onPressed: onPressed,
      ),
    ),
  );
}

class _MapBackButton extends StatelessWidget {
  const _MapBackButton();

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    child: SafeArea(
      bottom: false,
      right: false,
      minimum: const EdgeInsets.all(16),
      child: _Floating(
        shape: const CircleBorder(),
        color: Theme.of(context).colorScheme.surface,
        child: BackButton(
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
    ),
  );
}

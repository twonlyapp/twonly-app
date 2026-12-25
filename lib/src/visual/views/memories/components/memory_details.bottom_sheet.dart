import 'package:clock/clock.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/story_map_preview.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// What the details sheet asks its opener to show after it closes.
sealed class MemoryDetailsAction {
  const MemoryDetailsAction();
}

class MemoryDetailsOpenMap extends MemoryDetailsAction {
  const MemoryDetailsOpenMap(this.media);
  final MediaFile media;
}

class MemoryDetailsOpenChat extends MemoryDetailsAction {
  const MemoryDetailsOpenChat(this.group);
  final Group group;
}

class MemoryDetailsSheet extends StatelessWidget {
  const MemoryDetailsSheet({required this.media, super.key});

  final MediaFile media;

  @override
  Widget build(BuildContext context) {
    final material = MaterialLocalizations.of(context);
    final date = media.createdAt.toLocal();
    final text = Theme.of(context).textTheme;
    final subtitle = [
      material.formatTimeOfDay(TimeOfDay.fromDateTime(date)),
      _typeLabel(context),
      if (media.sizeInBytes != null) formatBytes(media.sizeInBytes!),
    ].join(' · ');

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              material.formatFullDate(date),
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            SelectableText(
              subtitle,
              style: text.bodyMedium?.copyWith(
                color: context.color.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            _LocationSection(media: media),
            _SavedInChatsSection(mediaId: media.mediaId),
          ],
        ),
      ),
    );
  }

  String _typeLabel(BuildContext context) => switch (media.type) {
    MediaType.image => context.lang.image,
    MediaType.video => context.lang.video,
    MediaType.gif => 'GIF',
    MediaType.audio => 'Audio',
  };
}

/// A card with an offline map preview that opens the full map, a single
/// pending line while the location is being found, or a muted note when the
/// memory has none.
class _LocationSection extends StatelessWidget {
  const _LocationSection({required this.media});
  final MediaFile media;

  LatLng? get _location {
    final latitude = media.locationLatitude;
    final longitude = media.locationLongitude;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      return null;
    }
    return LatLng(latitude, longitude);
  }

  @override
  Widget build(BuildContext context) {
    final location = _location;
    final muted = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: context.color.onSurfaceVariant,
    );

    if (location == null) {
      final pending = media.locationStatus == 'pending';
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 16,
              child: pending
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : MyIcon(
                      MyIcons.locationOnRounded,
                      size: 14,
                      color: context.color.onSurfaceVariant,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                pending
                    ? context.lang.memoryDetailsLocationPending
                    : context.lang.memoryDetailsNoLocation,
                style: muted,
              ),
            ),
          ],
        ),
      );
    }

    void openMap() => Navigator.pop<MemoryDetailsAction>(
      context,
      MemoryDetailsOpenMap(media),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Material(
        color: context.color.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: openMap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StoryMapPreview(
                points: [location],
                size: 140,
                borderRadius: BorderRadius.zero,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                child: Row(
                  children: [
                    MyIcon(
                      MyIcons.locationOnRounded,
                      size: 16,
                      color: context.color.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.lang.memoryDetailsLocation,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Text(
                            '${location.latitude.toStringAsFixed(6)}, '
                            '${location.longitude.toStringAsFixed(6)}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.color.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const MyIcon(MyIcons.mapOutlined, size: 18),
                      tooltip: context.lang.memoryDetailsOpenMap,
                      onPressed: openMap,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chips for the chats in which this media was saved, each opening its chat.
/// Shows nothing while loading or when the media was not saved in any chat.
class _SavedInChatsSection extends StatefulWidget {
  const _SavedInChatsSection({required this.mediaId});
  final String mediaId;

  @override
  State<_SavedInChatsSection> createState() => _SavedInChatsSectionState();
}

class _SavedInChatsSectionState extends State<_SavedInChatsSection> {
  List<Group> _groups = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final messages = await rust_messages.listMessages(
        input: db_messages.MessageQuery(
          filter: db_messages.MessageFilter.mediaIds,
          ids: [widget.mediaId],
          nowMs: clock.now().millisecondsSinceEpoch,
        ),
        transaction: currentDatabaseSession(),
      );
      final groupIds = <String>{
        for (final message in messages)
          if (message.mediaStored && !message.isStory) message.groupId,
      };
      final groups = <Group>[];
      for (final groupId in groupIds) {
        final group = await rust_groups.getGroup(
          id: groupId,
          transaction: currentDatabaseSession(),
        );
        if (group != null) groups.add(group);
      }
      if (!mounted) return;
      setState(() => _groups = groups);
    } catch (e) {
      Log.error('Could not load chats for memory: $e');
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
    alignment: Alignment.topCenter,
    child: _groups.isEmpty
        ? const SizedBox(width: double.infinity)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.lang.memoryDetailsSavedInChats(_groups.length),
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: context.color.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final group in _groups)
                    ActionChip(
                      avatar: AvatarIcon(group: group, fontSize: 10),
                      label: Text(
                        group.groupName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      tooltip: context.lang.contextMenuOpenChat,
                      shape: const StadiumBorder(),
                      onPressed: () => Navigator.pop<MemoryDetailsAction>(
                        context,
                        MemoryDetailsOpenChat(group),
                      ),
                    ),
                ],
              ),
            ],
          ),
  );
}

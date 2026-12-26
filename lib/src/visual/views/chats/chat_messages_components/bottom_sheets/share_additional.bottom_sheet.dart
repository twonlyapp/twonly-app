import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/core/database/app/stickers/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/memories/memories.service.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/webxdc/webxdc.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/emoji_picker/config.dart';
import 'package:twonly/src/visual/components/resizable_picker.dart';
import 'package:twonly/src/visual/components/sticker_picker.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor.view.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/share_location.bottom_sheet.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/webxdc_store.bottom_sheet.dart';
import 'package:twonly/src/visual/views/memories/components/memory_thumbnail.comp.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';
import 'package:twonly/src/visual/views/shared/select_contacts.view.dart';

/// Lets the user pick contacts and shares them in [group]. Sharing in a direct
/// chat also settles the hint that suggests it for that contact.
Future<void> pickAndShareContacts(BuildContext context, Group group) async {
  final lang = context.lang;
  final selectedContacts =
      await context.navPush(
            SelectContactsView(
              text: SelectedContactView(
                title: lang.shareContactsTitle,
                submitButton: (_, _) => lang.shareContactsSubmit,
                submitIcon: MyIcons.shareOutlined,
              ),
            ),
          )
          as List<int>?;
  if (selectedContacts == null || selectedContacts.isEmpty) return;
  await RustApi.insertAndSendContactShare(
    groupId: group.groupId,
    contactIds: Int64List.fromList(selectedContacts),
  );
  if (!group.isDirectChat) return;
  final members = joinedGroupContacts(
    await watchRustDatabase(
      (control) => rust_groups.watchGroupContacts(
        input: db_groups.GroupMembersQuery(
          groupId: group.groupId,
          orderForChats: true,
        ),
        control: control,
      ),
    ).first,
  ).map((row) => row.$1).toList(growable: false);
  if (members.isEmpty) return;
  await rust_contacts.updateContact(
    id: members.first.userId,
    patch: ContactPatch(
      askForFriendPromotions: NullableInt(value: databaseNullableFlag(false)),
    ),
    transaction: currentDatabaseSession(),
  );
}

class ShareAdditionalView extends StatefulWidget {
  const ShareAdditionalView({
    required this.group,
    required this.onDismiss,
    required this.initialHeight,
    required this.resizeConfig,
    required this.onStickerSelected,
    super.key,
  });

  final Group group;
  final VoidCallback onDismiss;
  final double initialHeight;
  final ResizeConfig resizeConfig;
  final ValueChanged<LocalSticker> onStickerSelected;

  @override
  State<ShareAdditionalView> createState() => _ShareAdditionalViewState();
}

class _ShareAdditionalViewState extends State<ShareAdditionalView> {
  /// The memories fill the unexpanded panel except for this much, which goes to
  /// the handle, the entries and a glimpse of the stickers.
  static const _heightAroundStrip = 144.0;
  static const _minStripHeight = 76.0;

  /// Whether the store has anything for this chat. Taken from the last
  /// catalog read so the panel opens without waiting; [_checkAppStore] then
  /// corrects it from the cached catalog and, now and then, the server.
  late bool _showAppStore =
      WebxdcService.cachedOffersApps(widget.group) ?? false;

  @override
  void initState() {
    super.initState();
    unawaited(_checkAppStore());
  }

  Future<void> _checkAppStore() async {
    await _updateAppStore();
    if (await WebxdcService.refreshCatalogIfStale()) {
      await _updateAppStore();
    }
  }

  Future<void> _updateAppStore() async {
    final offersApps = await WebxdcService.offersApps(widget.group);
    if (mounted && offersApps != _showAppStore) {
      setState(() => _showAppStore = offersApps);
    }
  }

  Future<void> openShareContactView() async {
    final group = widget.group;
    final pushContext = context;
    widget.onDismiss();
    await pickAndShareContacts(pushContext, group);
  }

  Future<void> openAppStore() async {
    widget.onDismiss();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WebxdcStoreView(group: widget.group),
    );
  }

  Future<void> openLocationSharing() async {
    widget.onDismiss();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ShareLocationView(group: widget.group),
    );
  }

  /// Picks an image from the memories (or the device gallery) and opens it in
  /// the editor, addressed to this chat.
  Future<void> openMemories() async {
    // Dismissing removes this panel, so the navigator is taken beforehand.
    final navigator = Navigator.of(context);
    final title = context.lang.memoriesMenu;
    widget.onDismiss();
    final path = await navigator.push<String>(
      MemoriesPickerView.route(title: title),
    );
    if (path == null) return;
    await _openInEditor(navigator, path);
  }

  /// Shares a memory picked straight from the strip below the buttons.
  Future<void> shareMemory(String path) async {
    final navigator = Navigator.of(context);
    widget.onDismiss();
    await _openInEditor(navigator, path);
  }

  /// Opens the image at [path] in the editor, addressed to this chat.
  Future<void> _openInEditor(NavigatorState navigator, String path) async {
    final mediaId = await RustApi.initializeMediaUpload(
      mediaType: MediaType.image.name,
      displayLimitInMilliseconds: userService.currentUser.defaultShowTime,
      isDraftMedia: false,
    );
    final mediaService = await MediaFileService.fromMediaId(mediaId);
    if (mediaService == null) {
      Log.error('Could not create new media file for a memory share');
      return;
    }
    File(path).copySync(mediaService.originalPath.path);
    await CacheCleanupService.discardCopy(path);

    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => ShareImageEditorView(
          mediaFileService: mediaService,
          sharedFromGallery: true,
          sendToGroup: widget.group,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(
          child: _entry(
            icon: const MyIcon(MyIcons.accountCircle),
            label: context.lang.shareContactsMenu,
            onTap: openShareContactView,
          ),
        ),
        Expanded(
          child: _entry(
            icon: const MyIcon(MyIcons.photoLibraryOutlined),
            label: context.lang.memoriesMenu,
            onTap: openMemories,
          ),
        ),
        if (_showAppStore)
          Expanded(
            child: _entry(
              icon: const MyIcon(MyIcons.appsRounded),
              label: context.lang.webxdcStoreMenu,
              onTap: openAppStore,
            ),
          ),
        Expanded(
          child: _entry(
            icon: const MyIcon(MyIcons.locationOnOutlined),
            label: context.lang.liveLocationMenu,
            onTap: openLocationSharing,
          ),
        ),
      ],
    );
    return ResizablePicker(
      initialHeight: widget.initialHeight,
      resizeConfig: widget.resizeConfig,
      backgroundColor: context.color.surfaceContainer,
      handleLabel: MaterialLocalizations.of(context).bottomSheetLabel,
      keyPrefix: 'additionalPicker',
      builder: (controller) => StickerPicker(
        onStickerSelected: widget.onStickerSelected,
        scrollController: controller,
        leading: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
              child: entries,
            ),
            _MemoriesStrip(
              height: math.max(
                _minStripHeight,
                widget.initialHeight - _heightAroundStrip,
              ),
              onSelected: shareMemory,
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry({
    required Widget icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: context.color.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: icon,
          ),
          const SizedBox(height: 6),
          Text(label, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// A horizontal row of the newest image memories. Tapping one hands its
/// full-resolution file to [onSelected].
class _MemoriesStrip extends StatefulWidget {
  const _MemoriesStrip({required this.height, required this.onSelected});

  final double height;
  final Future<void> Function(String path) onSelected;

  @override
  State<_MemoriesStrip> createState() => _MemoriesStripState();
}

class _MemoriesStripState extends State<_MemoriesStrip> {
  late final MemoriesService _memories = MemoriesService();
  String? _resolvingMediaId;

  @override
  void dispose() {
    _memories.dispose();
    super.dispose();
  }

  Future<void> _select(MemoryItem item) async {
    if (_resolvingMediaId != null) return;
    setState(() => _resolvingMediaId = item.mediaService.mediaFile.mediaId);
    String? path;
    try {
      path = await StickerService.resolveMediaPath(item.mediaService);
    } on Object catch (error, stackTrace) {
      Log.error(
        'Could not resolve a memory for sharing',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!mounted) return;
    setState(() => _resolvingMediaId = null);
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.lang.memoriesLoadFailed)),
      );
      return;
    }
    await widget.onSelected(path);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<MemoriesState>(
      stream: _memories.watchState,
      initialData: _memories.currentState,
      builder: (context, snapshot) {
        final state = snapshot.data ?? _memories.currentState;
        final items = state.galleryItems
            .where(
              (item) => item.mediaService.mediaFile.type == MediaType.image,
            )
            .toList(growable: false);
        if (items.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: state.isLoading
                  ? const ThreeRotatingDots(size: 24)
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        context.lang.memoriesEmpty,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: context.color.onSurfaceVariant),
                      ),
                    ),
            ),
          );
        }
        return SizedBox(
          height: widget.height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = items[index];
              final resolving =
                  _resolvingMediaId == item.mediaService.mediaFile.mediaId;
              return AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      HeroMode(
                        enabled: false,
                        child: MemoriesThumbnailComp(
                          galleryItem: item,
                          index: index,
                          onTap: () => _select(item),
                          precacheOnPress: false,
                        ),
                      ),
                      if (resolving)
                        const ColoredBox(
                          color: Color(0x66000000),
                          child: Center(child: ThreeRotatingDots(size: 20)),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

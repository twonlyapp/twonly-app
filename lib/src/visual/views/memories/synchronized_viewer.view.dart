import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/services/stickers.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/memories/memories.service.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/delete_memories_dialog.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/components/sticker_preview.dialog.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor.view.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/action_button.dart';
import 'package:twonly/src/visual/views/memories/components/flashback_viewer_actions.comp.dart';
import 'package:twonly/src/visual/views/memories/components/memory_details.bottom_sheet.dart';
import 'package:twonly/src/visual/views/memories/components/synchronized_viewer_actions_toolbar.comp.dart';
import 'package:twonly/src/visual/views/memories/components/synchronized_viewer_item.comp.dart';
import 'package:twonly/src/visual/views/memories/components/viewer_blurred_backdrop.comp.dart';
import 'package:twonly/src/visual/views/memories/memories_map.view.dart';

class SynchronizedImageViewerScreen extends StatefulWidget {
  const SynchronizedImageViewerScreen({
    required this.galleryItems,
    required this.initialIndex,
    required this.activeMediaIdNotifier,
    this.flashbackLabels,
    this.onJumpTo,
    super.key,
  });

  final List<MemoryItem> galleryItems;
  final int initialIndex;
  final ValueNotifier<String?> activeMediaIdNotifier;

  /// "One year ago", ... per media id. When set, the viewer shows flashbacks:
  /// the label of the current memory sits at the top and the only actions are
  /// sharing it and jumping to it in the timeline.
  final Map<String, String>? flashbackLabels;

  /// Scrolls the timeline to the memory; the viewer closes once it completes.
  final Future<void> Function(String mediaId)? onJumpTo;

  @override
  State<SynchronizedImageViewerScreen> createState() =>
      _SynchronizedImageViewerScreenState();
}

class _SynchronizedImageViewerScreenState
    extends State<SynchronizedImageViewerScreen> {
  late PageController _verticalPager;
  late PageController _horizontalPager;
  late ValueNotifier<String> _currentlyViewedMediaIdNotifier;
  final ValueNotifier<double> _backdropOpacityNotifier = ValueNotifier(1);

  final Set<String> _favoritedMediaIds = {};
  bool _isSaving = false;
  bool _isCreatingSticker = false;
  final Set<String> _storedMediaIds = {};

  /// Media whose screen-size decode is running.
  final Set<String> _precachingMediaIds = {};

  late int _currentIndex;
  bool _isZoomed = false;
  bool _isJumping = false;

  /// Whether the info button and the actions are shown. They fade out after
  /// [_controlsHideDelay] without interaction and come back on a tap.
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;
  static const Duration _controlsHideDelay = Duration(seconds: 3);

  bool get _showControls => _controlsVisible && !_isZoomed;

  bool get _isFlashback => widget.flashbackLabels != null;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _currentIndex = widget.initialIndex;
    final initialId =
        widget.galleryItems[widget.initialIndex].mediaService.mediaFile.mediaId;
    _currentlyViewedMediaIdNotifier = ValueNotifier(initialId);
    // Usually started by the grid when the finger went down already, so the
    // image is ready by the time the opening transition lands.
    _precacheNeighbours(_currentIndex);

    _horizontalPager = PageController(initialPage: widget.initialIndex);
    _verticalPager = PageController(initialPage: 1);
    _scheduleHideControls();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _verticalPager.addListener(_onVerticalScrollUpdated);
      }
    });

    for (final item in widget.galleryItems) {
      if (item.mediaService.mediaFile.isFavorite) {
        _favoritedMediaIds.add(item.mediaService.mediaFile.mediaId);
      }
      if (item.mediaService.mediaFile.stored ||
          (item.mediaService.storedPath.existsSync() &&
              item.mediaService.storedPath.lengthSync() > 0)) {
        _storedMediaIds.add(item.mediaService.mediaFile.mediaId);
      }
    }
  }

  Future<void> _storeMediaFile() async {
    final item = widget.galleryItems[_currentIndex];
    final mediaId = item.mediaService.mediaFile.mediaId;
    setState(() => _isSaving = true);
    try {
      await item.mediaService.storeMediaFile();
      if (mounted) {
        setState(() {
          _storedMediaIds.add(mediaId);
        });
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _createSticker() async {
    if (_isCreatingSticker) return;
    final media = widget.galleryItems[_currentIndex].mediaService;
    setState(() => _isCreatingSticker = true);
    StickerOutput? draft;
    try {
      draft = await StickerService.prepareFromMedia(media);
    } on Object {
      if (mounted) showSnackbar(context, context.lang.stickerCreateFailed);
    } finally {
      if (mounted) setState(() => _isCreatingSticker = false);
    }
    if (!mounted || draft == null) return;
    final sticker = await showStickerDraftPreview(
      context,
      draft,
      onSave: StickerService.store,
    );
    if (!mounted || sticker == null) return;
    showSnackbar(
      context,
      context.lang.stickerAdded,
      level: SnackbarLevel.success,
    );
  }

  Future<void> _toggleFavorite(String mediaId) async {
    final wasFavorite = _favoritedMediaIds.contains(mediaId);
    final isFavoriteNow = !wasFavorite;

    setState(() {
      if (isFavoriteNow) {
        _favoritedMediaIds.add(mediaId);
      } else {
        _favoritedMediaIds.remove(mediaId);
      }
    });

    await rust_mediafiles.updateMediaFiles(
      id: mediaId,
      patch: MediaFilePatch(isFavorite: isFavoriteNow),
      transaction: currentDatabaseSession(),
    );
  }

  /// Restarts the countdown after which the controls fade out.
  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!_controlsVisible) return;
    _hideControlsTimer = Timer(_controlsHideDelay, _hideControlsIfIdle);
  }

  void _hideControlsIfIdle() {
    if (!mounted) return;
    // Keep them while a sheet, dialog or other screen is on top, while an
    // action is running, and for screen reader users, who cannot see a tap
    // would bring them back.
    final isCovered = !(ModalRoute.of(context)?.isCurrent ?? true);
    if (isCovered ||
        _isSaving ||
        _isCreatingSticker ||
        MediaQuery.accessibleNavigationOf(context)) {
      _scheduleHideControls();
      return;
    }
    setState(() => _controlsVisible = false);
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleHideControls();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _restoreSystemUI() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _restoreSystemUI();
    _verticalPager
      ..removeListener(_onVerticalScrollUpdated)
      ..dispose();
    _horizontalPager.dispose();
    _currentlyViewedMediaIdNotifier.dispose();
    _backdropOpacityNotifier.dispose();
    super.dispose();
  }

  void _onVerticalScrollUpdated() {
    if (!_verticalPager.hasClients) return;
    final page = _verticalPager.page ?? 1.0;

    // Map vertical dragging proximity directly to square-root backdrop opacities
    final linearFraction = min(1, max(0, page)).toDouble();
    _backdropOpacityNotifier.value = linearFraction * linearFraction;
  }

  void _onPageSnapped(int index) {
    if (index == 0) {
      _triggerSynchronizedPop();
    }
  }

  void _triggerSynchronizedPop() {
    _restoreSystemUI();
    final targetId = _currentlyViewedMediaIdNotifier.value;

    if (widget.activeMediaIdNotifier.value != targetId) {
      widget.activeMediaIdNotifier.value = targetId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.maybeOf(context)?.pop(true);
      });
    } else {
      Navigator.maybeOf(context)?.pop(true);
    }
  }

  Future<void> _jumpToMemory() async {
    final onJumpTo = widget.onJumpTo;
    if (onJumpTo == null || _isJumping) return;
    _isJumping = true;
    _restoreSystemUI();
    await onJumpTo(_currentlyViewedMediaIdNotifier.value);
    if (mounted) Navigator.maybeOf(context)?.pop(true);
  }

  Future<void> _deleteFile() async {
    final item = widget.galleryItems[_currentIndex];
    // A pending upload is no backup yet, so local removal would lose it.
    final hasCloudBackup =
        item.mediaService.mediaFile.cloudState == CloudState.uploaded;

    final deleteCompletely = await showDeleteMemoriesDialog(
      context: context,
      count: 1,
      hasCloudBackup: hasCloudBackup,
    );

    if (deleteCompletely == null) return;

    try {
      await MemoriesService.deleteMemory(
        item.mediaService,
        completely: deleteCompletely,
      );
    } catch (error) {
      if (mounted) showSnackbar(context, error.toString());
      return;
    }
    if (!mounted) return;

    if (deleteCompletely || !hasCloudBackup) {
      widget.galleryItems.removeAt(_currentIndex);

      if (widget.galleryItems.isEmpty) {
        if (mounted) Navigator.pop(context, true);
        return;
      }

      if (_currentIndex >= widget.galleryItems.length) {
        _currentIndex = widget.galleryItems.length - 1;
      }

      final newId =
          widget.galleryItems[_currentIndex].mediaService.mediaFile.mediaId;
      _currentlyViewedMediaIdNotifier.value = newId;
      widget.activeMediaIdNotifier.value = newId;

      setState(() {});
    }
  }

  Future<void> _exportFile() async {
    final item = widget.galleryItems[_currentIndex].mediaService;

    if (!item.storedPath.existsSync()) {
      await item.storeMediaFile();
      if (!mounted) return;
      if (userService.currentUser.storeMediaFilesInGallery) {
        showSnackbar(
          context,
          context.lang.galleryExportSuccess,
          level: SnackbarLevel.success,
        );
        return;
      }
    }

    try {
      await item.saveToGallery();
      if (!mounted) return;
      showSnackbar(
        context,
        context.lang.galleryExportSuccess,
        level: SnackbarLevel.success,
      );
    } catch (e) {
      if (!mounted) return;
      showSnackbar(
        context,
        e.toString(),
        level: SnackbarLevel.success,
      );
    }
  }

  Future<void> _showDetails() async {
    final media = widget.galleryItems[_currentIndex].mediaService;
    await media.updateFromDB();
    if (!mounted) return;
    final action = await showModalBottomSheet<MemoryDetailsAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => StreamBuilder<MediaFile?>(
        stream: watchRustDatabase(
          (control) => rust_mediafiles
              .watchMediaFiles(
                input: db_mediafiles.MediaQuery(
                  filter: db_mediafiles.MediaFilter.ids,
                  ids: [media.mediaFile.mediaId].toList(),
                ),
                control: control,
              )
              .map(orderedMediaFiles),
        ).map((rows) => rows.isEmpty ? null : rows.single),
        initialData: media.mediaFile,
        builder: (_, snapshot) =>
            MemoryDetailsSheet(media: snapshot.data ?? media.mediaFile),
      ),
    );
    if (!mounted || action == null) return;
    _restoreSystemUI();
    switch (action) {
      case MemoryDetailsOpenMap(:final media):
        await context.navPush(MemoriesMapView(initialMedia: media));
      case MemoryDetailsOpenChat(:final group):
        final chatRoute = Routes.chatsMessages(group.groupId);
        final currentRoute = GoRouter.of(
          context,
        ).routerDelegate.currentConfiguration.uri.path;
        if (currentRoute == chatRoute) {
          // Opened from this very chat: close the viewer to reveal it.
          Navigator.pop(context);
          return;
        }
        await context.push(chatRoute, extra: group);
    }
    if (mounted) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  Future<void> _shareMediaFile() async {
    final orgMediaService = widget.galleryItems[_currentIndex].mediaService;

    final mediaId = await RustApi.initializeMediaUpload(
      mediaType: orgMediaService.mediaFile.type.name,
      displayLimitInMilliseconds: userService.currentUser.defaultShowTime,
      isDraftMedia: false,
    );
    final newMediaService = await MediaFileService.fromMediaId(mediaId);
    if (newMediaService == null) {
      Log.error('Could not create new mediaFile');
      return;
    }

    if (orgMediaService.storedPath.existsSync()) {
      orgMediaService.storedPath.copySync(newMediaService.originalPath.path);
    } else if (orgMediaService.tempPath.existsSync()) {
      orgMediaService.tempPath.copySync(newMediaService.originalPath.path);
    }

    if (!mounted) return;

    await context.navPush(
      ShareImageEditorView(
        mediaFileService: newMediaService,
        sharedFromGallery: true,
        flashbackLabel:
            widget.flashbackLabels?[orgMediaService.mediaFile.mediaId],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.galleryItems.isEmpty) {
      return const SizedBox.shrink();
    }

    final orgMediaService = widget.galleryItems[_currentIndex].mediaService;
    final currentMediaId = orgMediaService.mediaFile.mediaId;
    final blurredBackdrop = ViewerBlurredBackdropComp(media: orgMediaService);

    return PopScope<Object?>(
      onPopInvokedWithResult: (didPop, result) {
        _restoreSystemUI();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Any touch counts as activity and keeps the controls up a while.
        body: Listener(
          onPointerDown: (_) => _scheduleHideControls(),
          child: ValueListenableBuilder<double>(
            valueListenable: _backdropOpacityNotifier,
            builder: (context, opacity, child) {
              return ColoredBox(
                color: context
                    .appColor(AppColor.mediaBackground)
                    .withValues(
                      alpha: opacity,
                    ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Fades out with the backdrop while swiping down to close.
                    Opacity(opacity: opacity, child: blurredBackdrop),
                    child!,
                  ],
                ),
              );
            },
            child: PageView(
              controller: _verticalPager,
              scrollDirection: Axis.vertical,
              physics: _isZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
              onPageChanged: _onPageSnapped,
              children: [
                //Fully transparent dismissal trigger anchor
                const SizedBox.expand(),

                Stack(
                  children: [
                    // A photo catches its own taps, to zoom on a double tap
                    // without the single tap toggling the controls as well.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleControls,
                      child: PageView.builder(
                        controller: _horizontalPager,
                        physics: _isZoomed
                            ? const NeverScrollableScrollPhysics()
                            : const BouncingScrollPhysics(),
                        itemCount: widget.galleryItems.length,
                        onPageChanged: (idx) {
                          setState(() {
                            _currentIndex = idx;
                          });
                          final newMediaId = widget
                              .galleryItems[idx]
                              .mediaService
                              .mediaFile
                              .mediaId;
                          _currentlyViewedMediaIdNotifier.value = newMediaId;
                          widget.activeMediaIdNotifier.value = newMediaId;
                          _precacheNeighbours(idx);
                        },
                        itemBuilder: (context, index) {
                          return SynchronizedViewerItemComp(
                            item: widget.galleryItems[index],
                            currentlyViewedMediaIdNotifier:
                                _currentlyViewedMediaIdNotifier,
                            onTap: _toggleControls,
                            onZoomChanged: (zoomed) {
                              if (_isZoomed != zoomed) {
                                setState(() {
                                  _isZoomed = zoomed;
                                });
                              }
                            },
                          );
                        },
                      ),
                    ),

                    if (_isFlashback)
                      Positioned(
                        top: MediaQuery.paddingOf(context).top + 16,
                        left: 16,
                        right: 16,
                        child: AnimatedOpacity(
                          opacity: _showControls ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: IgnorePointer(
                            child: Center(
                              child: _FlashbackLabelCard(
                                label:
                                    widget.flashbackLabels![currentMediaId] ??
                                    '',
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      Positioned(
                        top: MediaQuery.paddingOf(context).top + 16,
                        right: 16,
                        child: AnimatedOpacity(
                          opacity: _showControls ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: IgnorePointer(
                            ignoring: !_showControls,
                            child: ActionButton(
                              MyIcons.infoOutline,
                              tooltipText: context.lang.memoryDetailsTitle,
                              onPressed: _showDetails,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: MediaQuery.paddingOf(context).bottom + 16,
                      left: 0,
                      right: 0,
                      child: AnimatedOpacity(
                        opacity: _showControls ? 1 : 0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeInOut,
                        child: IgnorePointer(
                          ignoring: !_showControls,
                          child: Center(
                            child: _isFlashback
                                ? FlashbackViewerActionsComp(
                                    onShare: _shareMediaFile,
                                    onJumpTo: widget.onJumpTo == null
                                        ? null
                                        : _jumpToMemory,
                                  )
                                : SynchronizedViewerActionsToolbarComp(
                                    isFavorite: _favoritedMediaIds.contains(
                                      currentMediaId,
                                    ),
                                    onShare: _shareMediaFile,
                                    onExport: _exportFile,
                                    onToggleFavorite: () =>
                                        _toggleFavorite(currentMediaId),
                                    showCreateStickerButton:
                                        orgMediaService.mediaFile.type ==
                                        MediaType.image,
                                    onCreateSticker: _createSticker,
                                    isCreatingSticker: _isCreatingSticker,
                                    onDelete: _deleteFile,
                                    showStoreButton: !_storedMediaIds.contains(
                                      currentMediaId,
                                    ),
                                    onStore: _storeMediaFile,
                                    isImageSaving: _isSaving,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// How many memories on each side of the current one are decoded ahead.
  /// At screen size each takes about 12 MB of the image cache.
  static const int _precacheRadius = 3;

  /// Decodes the current memory at screen size and then its neighbours,
  /// closest first, so swiping shows the next one without waiting. The
  /// current one goes alone first, as the decodes share the CPU. Memories that
  /// fell out of the cache since are decoded again.
  void _precacheNeighbours(int index) {
    final current = _precache(index);
    if (current == null) {
      _precacheAround(index);
    } else {
      unawaited(
        current.whenComplete(() {
          // Only if the user is still there.
          if (_currentIndex == index) _precacheAround(index);
        }),
      );
    }
  }

  void _precacheAround(int index) {
    for (var distance = 1; distance <= _precacheRadius; distance++) {
      _precache(index + distance)?.ignore();
      _precache(index - distance)?.ignore();
    }
  }

  /// Starts decoding the memory at [index], or returns null when there is
  /// nothing to decode.
  Future<void>? _precache(int index) {
    if (!mounted || index < 0 || index >= widget.galleryItems.length) {
      return null;
    }
    final media = widget.galleryItems[index].mediaService;
    if (media.mediaFile.type == MediaType.video) return null;
    final mediaId = media.mediaFile.mediaId;
    if (_precachingMediaIds.contains(mediaId)) return null;
    final file = viewerSourceFile(media);
    if (file == null || isViewerImageCached(file)) return null;
    _precachingMediaIds.add(mediaId);
    return precacheViewerImage(file, source: 'memories viewer').whenComplete(
      () => _precachingMediaIds.remove(mediaId),
    );
  }
}

class _FlashbackLabelCard extends StatelessWidget {
  const _FlashbackLabelCard({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.appColor(AppColor.mediaScrim),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(
            label,
            key: ValueKey(label),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: context.appColor(AppColor.mediaForeground),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}

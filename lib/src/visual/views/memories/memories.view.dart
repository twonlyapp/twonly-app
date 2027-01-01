import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_flashbacks.model.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/memories/memories.service.dart';
import 'package:twonly/src/services/memories/memories_cloud.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/alert.dialog.dart';
import 'package:twonly/src/visual/components/delete_memories_dialog.comp.dart';
import 'package:twonly/src/visual/components/draggable_scrollbar.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/memories/components/cloud_backup_promo.comp.dart';
import 'package:twonly/src/visual/views/memories/components/flashback_banner.comp.dart';
import 'package:twonly/src/visual/views/memories/components/memory_thumbnail.comp.dart';
import 'package:twonly/src/visual/views/memories/components/selection_menu.comp.dart';
import 'package:twonly/src/visual/views/memories/memories_map.view.dart';
import 'package:twonly/src/visual/views/memories/synchronized_viewer.view.dart';

class MemoriesView extends StatefulWidget {
  const MemoriesView({required this.selection, super.key});

  /// Where the view publishes its selection while one is open, for the home
  /// view to show the actions in place of its navigation bar.
  final ValueNotifier<MemoriesSelection?> selection;

  @override
  State<MemoriesView> createState() => MemoriesViewState();
}

class MemoriesViewState extends State<MemoriesView>
    with
        AutomaticKeepAliveClientMixin<MemoriesView>,
        SingleTickerProviderStateMixin<MemoriesView> {
  late final MemoriesService _service;
  final ValueNotifier<String?> _activeMediaIdNotifier = ValueNotifier(null);
  final ScrollController _scrollController = ScrollController();

  /// Grid tiles by media id, to measure where a built tile really is.
  final Map<String, GlobalKey> _tileKeys = {};
  bool _isViewingFlashback = false;

  final Set<String> _selectedMediaIds = {};
  bool _filterFavoritesOnly = false;
  bool get _selectionMode =>
      _selectedMediaIds.isNotEmpty || _dragAnchorId != null;

  /// The media ids in the order the grid shows them, for selecting the
  /// range a finger sweeps over.
  List<String> _gridOrder = const [];
  Map<String, int> _gridIndex = const {};

  /// The tile a drag selection started on; null when none is under way.
  String? _dragAnchorId;
  String? _dragLastId;

  /// The selection from before the drag, which tiles the drag leaves again
  /// return to.
  Set<String> _dragBaseSelection = const {};

  /// Whether the drag selects tiles or, started on a selected one, clears
  /// them.
  bool _dragSelects = true;
  Offset? _dragPointer;

  final GlobalKey _scrollAreaKey = GlobalKey();
  late final Ticker _autoScrollTicker = createTicker(_onAutoScrollTick);
  Duration _lastAutoScrollTick = Duration.zero;
  bool _publishScheduled = false;

  bool _isUsageLimitReached = false;

  @override
  void initState() {
    super.initState();
    _service = MemoriesService(isMemoriesTab: true);
    _activeMediaIdNotifier.addListener(_onActiveMediaChanged);
    _checkUsage();
  }

  Future<void> _checkUsage() async {
    FrbMemoriesUsage? usage;
    try {
      usage = await RustApi.getMemoriesUsage();
    } catch (_) {}
    if (usage != null &&
        usage.maxBytes > 0 &&
        usage.currentBytes >= usage.maxBytes) {
      if (mounted) {
        setState(() {
          _isUsageLimitReached = true;
        });
      }
    }
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _autoScrollTicker.dispose();
    _activeMediaIdNotifier.removeListener(_onActiveMediaChanged);
    _scrollController.dispose();
    _service.dispose();
    _activeMediaIdNotifier.dispose();
    super.dispose();
  }

  /// The months and their gallery indices as the grid shows them, honoring the
  /// favorites filter.
  (List<String>, Map<String, List<int>>) _visibleMonths(MemoriesState state) {
    if (!_filterFavoritesOnly) return (state.months, state.orderedByMonth);
    final months = <String>[];
    final orderedByMonth = <String, List<int>>{};
    for (final month in state.months) {
      final favIndices = (state.orderedByMonth[month] ?? [])
          .where(
            (idx) => state.galleryItems[idx].mediaService.mediaFile.isFavorite,
          )
          .toList();
      if (favIndices.isNotEmpty) {
        months.add(month);
        orderedByMonth[month] = favIndices;
      }
    }
    return (months, orderedByMonth);
  }

  void _onActiveMediaChanged() {
    if (_isViewingFlashback) return;
    final mediaId = _activeMediaIdNotifier.value;
    if (mediaId == null) return;
    _scrollToMedia(mediaId);
  }

  void _scrollToMedia(String mediaId) {
    final state = _service.currentState;
    if (state.isEmpty) return;

    final index = state.galleryItems.indexWhere(
      (item) => item.mediaService.mediaFile.mediaId == mediaId,
    );
    if (index == -1) return;

    double offset = 56;
    if (state.flashbacks.items.isNotEmpty) {
      offset += 220;
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final itemWidth = (screenWidth - 8) / 4;
    final itemHeight = itemWidth * (16 / 9);
    final rowHeight = itemHeight + 2;

    final (months, orderedByMonth) = _visibleMonths(state);
    for (final month in months) {
      final indices = orderedByMonth[month]!;
      offset += 44;

      if (indices.contains(index)) {
        final localIdx = indices.indexOf(index);
        final row = localIdx ~/ 4;
        offset += row * rowHeight;
        break;
      } else {
        final totalRows = (indices.length + 3) ~/ 4;
        offset += totalRows * rowHeight;
      }
    }

    if (!_scrollController.hasClients) return;
    // Scrolls only as far as needed to show the tile, so a hero flying to or
    // from it starts and lands where the tile already is, rather than moving
    // the tile to the top of the screen first.
    final position = _scrollController.position;
    var rowTop = offset;
    var tileHeight = itemHeight;
    // A built tile is measured, as the estimate above ignores banners.
    final tile = _tileKeys[mediaId]?.currentContext?.findRenderObject();
    if (tile is RenderBox && tile.attached && tile.hasSize) {
      rowTop = RenderAbstractViewport.of(
        tile,
      ).getOffsetToReveal(tile, 0).offset;
      tileHeight = tile.size.height;
    }
    final rowBottom = rowTop + tileHeight;
    // The floating app bar may cover the top of the viewport.
    final visibleTop = position.pixels + kToolbarHeight;
    final visibleBottom = position.pixels + position.viewportDimension;
    final double target;
    if (rowTop < visibleTop) {
      target = rowTop - kToolbarHeight;
    } else if (rowBottom > visibleBottom) {
      target = rowBottom - position.viewportDimension;
    } else {
      return;
    }
    _scrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  Future<void> _openViewer(
    List<MemoryItem> items,
    int index, {
    bool isFlashback = false,
    Map<String, String>? flashbackLabels,
  }) async {
    if (isFlashback) {
      _isViewingFlashback = true;
    }
    _activeMediaIdNotifier.value = items[index].mediaService.mediaFile.mediaId;

    await Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 350),
        reverseTransitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (context, animation, secondaryAnimation) {
          return SynchronizedImageViewerScreen(
            galleryItems: items,
            initialIndex: index,
            activeMediaIdNotifier: _activeMediaIdNotifier,
            flashbackLabels: flashbackLabels,
            onJumpTo: isFlashback ? _jumpToMemory : null,
          );
        },
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: animation,
            child: child,
          );
        },
      ),
    );

    if (isFlashback) {
      _isViewingFlashback = false;
    }
  }

  Future<void> _openFlashback(MemoryFlashbacks flashbacks, int elapsed) async {
    final items = <MemoryItem>[];
    final labels = <String, String>{};
    var startIndex = 0;
    for (final MapEntry(key: groupElapsed, value: group)
        in flashbacks.items.entries) {
      if (groupElapsed == elapsed) startIndex = items.length;
      final label = memoryFlashbackLabel(
        context,
        flashbacks.period,
        groupElapsed,
      );
      for (final item in group) {
        items.add(item);
        labels[item.mediaService.mediaFile.mediaId] = label;
      }
    }
    if (items.isEmpty) return;
    await _openViewer(
      items,
      startIndex,
      isFlashback: true,
      flashbackLabels: labels,
    );
  }

  /// Scrolls the timeline to [mediaId] while the flashback viewer still covers
  /// it, so the viewer can close onto the memory.
  Future<void> _jumpToMemory(String mediaId) async {
    _isViewingFlashback = false;
    final item = _service.currentState.galleryItems
        .where((e) => e.mediaService.mediaFile.mediaId == mediaId)
        .firstOrNull;
    if (item == null || !mounted) return;
    if (_filterFavoritesOnly && !item.mediaService.mediaFile.isFavorite) {
      setState(() => _filterFavoritesOnly = false);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    _activeMediaIdNotifier.value = mediaId;
    _scrollToMedia(mediaId);
    // Let the grid build the target tile so the hero lands on it.
    await WidgetsBinding.instance.endOfFrame;
  }

  void _toggleSelection(String mediaId) {
    setState(() {
      if (_selectedMediaIds.contains(mediaId)) {
        _selectedMediaIds.remove(mediaId);
      } else {
        _selectedMediaIds.add(mediaId);
      }
    });
  }

  void _clearSelection() {
    _endDragSelection();
    setState(_selectedMediaIds.clear);
  }

  void _deleteSelection() => unawaited(_batchDelete());

  void _deleteSelectionLocally() =>
      unawaited(_batchDelete(forceDeleteCompletely: false));

  void _exportSelection() => unawaited(_batchExport());

  void _favoriteSelection() => unawaited(_batchFavorite());

  /// Hands the selection to the home view after the frame, as its bar
  /// rebuilds from it.
  void _schedulePublishSelection() {
    if (_publishScheduled) return;
    _publishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishScheduled = false;
      if (!mounted) return;
      widget.selection.value = _selectionMode ? _currentSelection() : null;
    });
  }

  MemoriesSelection _currentSelection() {
    final items = _service.currentState.galleryItems;
    var visibleCount = 0;
    var favoriteCount = 0;
    for (final item in items) {
      final file = item.mediaService.mediaFile;
      if (!_filterFavoritesOnly || file.isFavorite) visibleCount++;
      if (file.isFavorite && _selectedMediaIds.contains(file.mediaId)) {
        favoriteCount++;
      }
    }
    return MemoriesSelection(
      count: _selectedMediaIds.length,
      areAllSelected:
          visibleCount > 0 && _selectedMediaIds.length >= visibleCount,
      areAllFavorite:
          _selectedMediaIds.isNotEmpty &&
          favoriteCount == _selectedMediaIds.length,
      onDone: _clearSelection,
      onSelectAll: _selectAll,
      onFavorite: _favoriteSelection,
      onExport: _exportSelection,
      onDelete: _deleteSelection,
      onDeleteLocally: userService.currentUser.isCloudBackupEnabled
          ? _deleteSelectionLocally
          : null,
    );
  }

  /// The id of the grid tile at [globalPosition], if one is built there.
  String? _tileIdAt(Offset globalPosition) {
    for (final MapEntry(key: mediaId, value: key) in _tileKeys.entries) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final local = box.globalToLocal(globalPosition);
      if (box.paintBounds.contains(local)) return mediaId;
    }
    return null;
  }

  bool _startsOnTile(Offset globalPosition) =>
      _tileIdAt(globalPosition) != null;

  /// Starts selecting the tiles a finger sweeps over, from the tile at
  /// [globalPosition]: all of them, or, started on a selected tile, none.
  void _startDragSelection(Offset globalPosition) {
    final mediaId = _tileIdAt(globalPosition);
    if (mediaId == null || !_gridIndex.containsKey(mediaId)) return;
    HapticFeedback.mediumImpact();
    _dragAnchorId = mediaId;
    _dragLastId = null;
    _dragPointer = globalPosition;
    _dragBaseSelection = Set.of(_selectedMediaIds);
    _dragSelects = !_selectedMediaIds.contains(mediaId);
    _selectDragRange(mediaId);
  }

  void _updateDragSelection(Offset globalPosition) {
    if (_dragAnchorId == null) return;
    _dragPointer = globalPosition;
    final mediaId = _tileIdAt(globalPosition);
    if (mediaId != null) _selectDragRange(mediaId);
    if (_autoScrollSpeed() != 0 && !_autoScrollTicker.isActive) {
      _lastAutoScrollTick = Duration.zero;
      _autoScrollTicker.start();
    }
  }

  void _endDragSelection() {
    if (_autoScrollTicker.isActive) _autoScrollTicker.stop();
    if (_dragAnchorId == null) return;
    setState(() {
      _dragAnchorId = null;
      _dragLastId = null;
      _dragPointer = null;
      _dragBaseSelection = const {};
    });
  }

  /// Sets every tile from the anchor to [mediaId] to the drag's state, and
  /// every other tile back to how it was before the drag.
  void _selectDragRange(String mediaId) {
    if (mediaId == _dragLastId) return;
    final from = _gridIndex[_dragAnchorId];
    final to = _gridIndex[mediaId];
    if (from == null || to == null) return;
    final first = from < to ? from : to;
    final last = from < to ? to : from;
    final next = Set.of(_dragBaseSelection);
    for (var i = first; i <= last; i++) {
      if (_dragSelects) {
        next.add(_gridOrder[i]);
      } else {
        next.remove(_gridOrder[i]);
      }
    }
    if (_dragLastId != null) HapticFeedback.selectionClick();
    _dragLastId = mediaId;
    setState(() {
      _selectedMediaIds
        ..clear()
        ..addAll(next);
    });
  }

  /// How fast the grid scrolls while the finger rests near its top or bottom
  /// edge during a drag selection, in pixels a second.
  double _autoScrollSpeed() {
    final pointer = _dragPointer;
    final box = _scrollAreaKey.currentContext?.findRenderObject();
    if (pointer == null || box is! RenderBox || !box.hasSize) return 0;
    const zone = 80.0;
    const maxSpeed = 1600.0;
    final y = box.globalToLocal(pointer).dy;
    // The app bar stays pinned in selection mode and the bottom bar floats
    // over the grid, so the edges are where those end.
    const top = kToolbarHeight;
    final bottom = box.size.height - MediaQuery.paddingOf(context).bottom;
    double ramp(double depth) {
      final t = (depth / zone).clamp(0.0, 1.0);
      return t * t * maxSpeed;
    }

    if (y < top + zone) return -ramp(top + zone - y);
    if (y > bottom - zone) return ramp(y - (bottom - zone));
    return 0;
  }

  void _onAutoScrollTick(Duration elapsed) {
    final dt = _lastAutoScrollTick == Duration.zero
        ? 1 / 60
        : (elapsed - _lastAutoScrollTick).inMicroseconds / 1e6;
    _lastAutoScrollTick = elapsed;
    final speed = _autoScrollSpeed();
    if (_dragAnchorId == null || speed == 0 || !_scrollController.hasClients) {
      _autoScrollTicker.stop();
      return;
    }
    final position = _scrollController.position;
    final target = (position.pixels + speed * dt).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != position.pixels) _scrollController.jumpTo(target);
    // Once the grid has moved, a different tile is under the finger.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pointer = _dragPointer;
      if (!mounted || pointer == null) return;
      final mediaId = _tileIdAt(pointer);
      if (mediaId != null) _selectDragRange(mediaId);
    });
  }

  void _onTapItem(String mediaId, int globalIndex) {
    if (_selectionMode) {
      _toggleSelection(mediaId);
    } else {
      final state = _service.currentState;
      var targetItems = state.galleryItems;
      var targetIndex = globalIndex;

      if (_filterFavoritesOnly) {
        targetItems = state.galleryItems
            .where((e) => e.mediaService.mediaFile.isFavorite)
            .toList();
        targetIndex = targetItems.indexWhere(
          (e) => e.mediaService.mediaFile.mediaId == mediaId,
        );
        if (targetIndex == -1) targetIndex = 0;
      }

      _openViewer(targetItems, targetIndex);
    }
  }

  void _selectAll() {
    setState(() {
      final items = _service.currentState.galleryItems;
      final targetIds = <String>{};

      for (final item in items) {
        if (_filterFavoritesOnly) {
          if (item.mediaService.mediaFile.isFavorite) {
            targetIds.add(item.mediaService.mediaFile.mediaId);
          }
        } else {
          targetIds.add(item.mediaService.mediaFile.mediaId);
        }
      }

      final areAllSelected = targetIds.every(_selectedMediaIds.contains);

      if (areAllSelected) {
        _selectedMediaIds.removeAll(targetIds);
      } else {
        _selectedMediaIds.addAll(targetIds);
      }
    });
  }

  Future<void> _showProgressDialog(
    String message,
    Future<void> Function(void Function(double progress) setProgress) task,
  ) async {
    final progressNotifier = ValueNotifier<double>(0);

    // Show non-dismissible progress dialog
    // ignore: unawaited_futures
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return PopScope(
          canPop: false,
          child: AlertDialog(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Text(
                  message,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 20),
                ValueListenableBuilder<double>(
                  valueListenable: progressNotifier,
                  builder: (context, progress, _) {
                    return Column(
                      children: [
                        LinearProgressIndicator(value: progress),
                        const SizedBox(height: 10),
                        Text(
                          '${(progress * 100).toInt()}%',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );

    try {
      await Future<void>.delayed(Duration.zero);
      await task((p) => progressNotifier.value = p);
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
      progressNotifier.dispose();
    }
  }

  Future<void> _batchDelete({bool? forceDeleteCompletely}) async {
    final count = _selectedMediaIds.length;
    final items = _service.currentState.galleryItems;
    final selectedList = _selectedMediaIds.toList();

    var deleteCompletely = forceDeleteCompletely;
    if (deleteCompletely == null) {
      // Removing only the local copy is offered when every selected memory
      // has a finished cloud backup; otherwise it would delete the only copy.
      final selectedItems = items.where(
        (e) => _selectedMediaIds.contains(e.mediaService.mediaFile.mediaId),
      );
      final hasCloudBackup =
          selectedItems.isNotEmpty &&
          selectedItems.every(
            (e) => e.mediaService.mediaFile.cloudState == CloudState.uploaded,
          );

      deleteCompletely = await showDeleteMemoriesDialog(
        context: context,
        count: count,
        hasCloudBackup: hasCloudBackup,
      );
    } else if (deleteCompletely) {
      final confirmed = await showAlertDialog(
        context,
        context.lang.deleteImageTitle,
        context.lang.deleteMemoriesBody(count),
      );
      if (!confirmed) return;
    }

    if (deleteCompletely == null || !mounted) return;
    final isCompletely = deleteCompletely;

    try {
      await _showProgressDialog(
        context.lang.memoriesDeletingProgress,
        (setProgress) async {
          for (var i = 0; i < selectedList.length; i++) {
            final mediaId = selectedList[i];
            final item = items
                .where((e) => e.mediaService.mediaFile.mediaId == mediaId)
                .firstOrNull;
            if (item != null) {
              await MemoriesService.deleteMemory(
                item.mediaService,
                completely: isCompletely,
              );
            }
            setProgress((i + 1) / selectedList.length);
          }
        },
      );
    } catch (error) {
      if (mounted) showSnackbar(context, error.toString());
      return;
    }

    if (!mounted) return;
    setState(_selectedMediaIds.clear);
    showSnackbar(
      context,
      isCompletely
          ? context.lang.memoriesDeleteSnackbarSuccess(count)
          : context.lang.memoriesRemovedLocallySnackbar(count),
      level: SnackbarLevel.success,
    );
  }

  Future<void> _batchExport() async {
    final items = _service.currentState.galleryItems;
    final selectedList = _selectedMediaIds.toList();
    if (selectedList.isEmpty) return;

    try {
      await _showProgressDialog(
        context.lang.memoriesExportingProgress,
        (setProgress) async {
          for (var i = 0; i < selectedList.length; i++) {
            final mediaId = selectedList[i];
            final item = items
                .where((e) => e.mediaService.mediaFile.mediaId == mediaId)
                .firstOrNull;
            if (item != null) {
              await item.mediaService.saveToGallery();
            }
            setProgress((i + 1) / selectedList.length);
          }
        },
      );

      setState(_selectedMediaIds.clear);

      if (!mounted) return;
      showSnackbar(
        context,
        context.lang.galleryExportSuccess,
        level: SnackbarLevel.success,
      );
    } catch (e) {
      if (!mounted) return;
      showSnackbar(context, e.toString());
    }
  }

  Future<void> _batchFavorite() async {
    final items = _service.currentState.galleryItems;
    final selectedList = _selectedMediaIds.toList();
    if (selectedList.isEmpty) return;

    var favCount = 0;
    for (final item in items) {
      if (selectedList.contains(item.mediaService.mediaFile.mediaId)) {
        if (item.mediaService.mediaFile.isFavorite) {
          favCount++;
        }
      }
    }
    final areAllFav =
        selectedList.isNotEmpty && favCount == selectedList.length;
    final targetFav = !areAllFav;

    await _showProgressDialog(
      targetFav
          ? context.lang.memoriesAddingToFavorites
          : context.lang.memoriesRemovingFromFavorites,
      (setProgress) async {
        for (var i = 0; i < selectedList.length; i++) {
          final mediaId = selectedList[i];
          await rust_mediafiles.updateMediaFiles(
            id: mediaId,
            patch: MediaFilePatch(isFavorite: targetFav),
            transaction: currentDatabaseSession(),
          );
          setProgress((i + 1) / selectedList.length);
        }
      },
    );

    setState(_selectedMediaIds.clear);
  }

  /// A long press on a tile selects it, and moving the finger on selects
  /// every tile up to the one under it. Once a selection is open a sideways
  /// drag that starts on a tile does the same without the wait, while an
  /// upward or downward one still scrolls.
  Map<Type, GestureRecognizerFactory> _dragSelectionGestures() {
    return {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(debugOwner: this),
            (recognizer) {
              recognizer
                ..onLongPressStart = (details) {
                  _startDragSelection(details.globalPosition);
                }
                ..onLongPressMoveUpdate = (details) {
                  _updateDragSelection(details.globalPosition);
                }
                ..onLongPressEnd = (_) {
                  _endDragSelection();
                }
                ..onLongPressCancel = _endDragSelection;
            },
          ),
      if (_selectionMode)
        _TileDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<_TileDragGestureRecognizer>(
              () => _TileDragGestureRecognizer(
                startsOnTile: _startsOnTile,
                debugOwner: this,
              ),
              (recognizer) {
                recognizer
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = (details) {
                    _startDragSelection(details.globalPosition);
                  }
                  ..onUpdate = (details) {
                    _updateDragSelection(details.globalPosition);
                  }
                  ..onEnd = (_) {
                    _endDragSelection();
                  }
                  ..onCancel = _endDragSelection;
              },
            ),
    };
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PopScope<Object?>(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectionMode) _clearSelection();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          StreamBuilder<MemoriesState>(
            initialData: _service.currentState,
            stream: _service.watchState,
            builder: (context, snapshot) {
              final state = snapshot.data ?? _service.currentState;

              if (state.isEmpty) {
                _schedulePublishSelection();
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        MyIcon(
                          MyIcons.photoLibraryOutlined,
                          size: 64,
                          color: context.color.onSurfaceVariant,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          context.lang.memoriesEmpty,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: context.color.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              final (months, orderedByMonth) = _visibleMonths(state);
              final flashbacks = state.flashbacks;
              final gridOrder = <String>[
                for (final month in months)
                  for (final idx in orderedByMonth[month]!)
                    state.galleryItems[idx].mediaService.mediaFile.mediaId,
              ];
              _gridOrder = gridOrder;
              _gridIndex = {
                for (var i = 0; i < gridOrder.length; i++) gridOrder[i]: i,
              };
              _schedulePublishSelection();

              return Column(
                children: [
                  ValueListenableBuilder(
                    valueListenable: memoriesCloudService.limitReached,
                    builder: (context, uploadRefused, banner) =>
                        _isUsageLimitReached || uploadRefused
                        ? banner!
                        : const SizedBox.shrink(),
                    child: Container(
                      color: context.color.error,
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 16,
                      ),
                      child: Text(
                        context.lang.memoriesBackupLimitReached,
                        style: TextStyle(
                          color: context.color.onError,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return DraggableScrollbar(
                          controller: _scrollController,
                          // Start the track below the app bar so the thumb
                          // never covers the toolbar actions.
                          topPadding: kToolbarHeight,
                          labelBuilder: (offset) {
                            final state = _service.currentState;
                            if (state.isEmpty || state.months.isEmpty) {
                              return null;
                            }

                            // Simple heuristic to find month by offset
                            double currentOffset = 56;
                            if (state.flashbacks.items.isNotEmpty) {
                              currentOffset += 220;
                            }

                            final screenWidth = MediaQuery.sizeOf(
                              context,
                            ).width;
                            final itemWidth = (screenWidth - 8) / 4;
                            final itemHeight = itemWidth * (16 / 9);
                            final rowHeight = itemHeight + 2;

                            for (final month in state.months) {
                              final indices = state.orderedByMonth[month]!;
                              final totalRows = (indices.length + 3) ~/ 4;
                              final monthHeight = 44 + (totalRows * rowHeight);

                              if (offset < currentOffset + monthHeight) {
                                return month;
                              }
                              currentOffset += monthHeight;
                            }
                            return state.months.last;
                          },
                          child: RawGestureDetector(
                            key: _scrollAreaKey,
                            gestures: _dragSelectionGestures(),
                            child: CustomScrollView(
                              controller: _scrollController,
                              physics: const BouncingScrollPhysics(),
                              slivers: [
                                SliverAppBar(
                                  automaticallyImplyLeading: false,
                                  title: _selectionMode
                                      ? Builder(
                                          builder: (context) => Text(
                                            context.lang.memoriesSelectedCount(
                                              _selectedMediaIds.length,
                                            ),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        )
                                      : const Text(
                                          'Memories',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                  pinned: _selectionMode,
                                  floating: true,
                                  snap: true,
                                  elevation: 0,
                                  backgroundColor: context.color.surface,
                                  actions: _selectionMode
                                      ? null
                                      : [
                                          if (state.isLoading)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 16,
                                                  ),
                                              child: Center(
                                                child: Tooltip(
                                                  message: context.lang
                                                      .migrationOfMemories(
                                                        state.filesToMigrate,
                                                      ),
                                                  child: SizedBox(
                                                    width: 20,
                                                    height: 20,
                                                    child: CircularProgressIndicator(
                                                      value: state
                                                          .migrationProgress,
                                                      strokeWidth: 2.5,
                                                      valueColor:
                                                          AlwaysStoppedAnimation(
                                                            context
                                                                .color
                                                                .primary,
                                                          ),
                                                      backgroundColor: context
                                                          .color
                                                          .primary
                                                          .withValues(
                                                            alpha: 0.2,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          IconButton(
                                            icon: MyIcon(
                                              _filterFavoritesOnly
                                                  ? MyIcons.favorite
                                                  : MyIcons.favoriteBorder,
                                              color: _filterFavoritesOnly
                                                  ? context.color.error
                                                  : null,
                                            ),
                                            onPressed: () {
                                              setState(() {
                                                _filterFavoritesOnly =
                                                    !_filterFavoritesOnly;
                                              });
                                            },
                                          ),
                                          IconButton(
                                            icon: const MyIcon(
                                              MyIcons.locationOnOutlined,
                                            ),
                                            tooltip:
                                                context.lang.memoriesMapTitle,
                                            onPressed: () => context.navPush(
                                              MemoriesMapView(
                                                favoritesOnly:
                                                    _filterFavoritesOnly,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            icon: const MyIcon(
                                              MyIcons.settingsOutlined,
                                            ),
                                            tooltip:
                                                context.lang.settingsMemories,
                                            onPressed: () => context.push<void>(
                                              Routes.settingsMemories,
                                            ),
                                          ),
                                        ],
                                ),
                                MemoriesFlashbackBannerComp(
                                  flashbacks: flashbacks,
                                  onOpenFlashback: (elapsed) =>
                                      _openFlashback(flashbacks, elapsed),
                                ),
                                const MemoriesCloudBackupPromoComp(),
                                for (final month in months) ...[
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      12,
                                      8,
                                      6,
                                    ),
                                    sliver: SliverToBoxAdapter(
                                      child: Text(
                                        month,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                  SliverGrid(
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 4,
                                          mainAxisSpacing: 2,
                                          crossAxisSpacing: 2,
                                          childAspectRatio: 9 / 16,
                                        ),
                                    delegate: SliverChildBuilderDelegate(
                                      (context, idx) {
                                        final globalIndex =
                                            orderedByMonth[month]![idx];
                                        final item =
                                            state.galleryItems[globalIndex];
                                        final mediaId =
                                            item.mediaService.mediaFile.mediaId;
                                        final isSelected = _selectedMediaIds
                                            .contains(
                                              mediaId,
                                            );

                                        return MemoriesThumbnailComp(
                                          key: _tileKeys.putIfAbsent(
                                            mediaId,
                                            GlobalKey.new,
                                          ),
                                          galleryItem: item,
                                          index: globalIndex,
                                          selectionMode: _selectionMode,
                                          isSelected: isSelected,
                                          activeMediaIdNotifier:
                                              _activeMediaIdNotifier,
                                          onTap: () =>
                                              _onTapItem(mediaId, globalIndex),
                                        );
                                      },
                                      childCount: orderedByMonth[month]!.length,
                                    ),
                                  ),
                                ],
                                SliverPadding(
                                  padding: EdgeInsets.only(
                                    bottom:
                                        MediaQuery.of(context).padding.bottom +
                                        150,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// A sideways drag that only competes for pointers that land on a grid tile,
/// so the rest of the view keeps its own gestures.
class _TileDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  _TileDragGestureRecognizer({required this.startsOnTile, super.debugOwner});

  final bool Function(Offset globalPosition) startsOnTile;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      super.isPointerAllowed(event) && startsOnTile(event.position);
}

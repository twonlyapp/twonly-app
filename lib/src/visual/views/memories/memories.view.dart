import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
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
import 'package:twonly/src/visual/views/memories/components/cloud_backup_promo.comp.dart';
import 'package:twonly/src/visual/views/memories/components/flashback_banner.comp.dart';
import 'package:twonly/src/visual/views/memories/components/memory_thumbnail.comp.dart';
import 'package:twonly/src/visual/views/memories/components/selection_menu.comp.dart';
import 'package:twonly/src/visual/views/memories/memories_map.view.dart';
import 'package:twonly/src/visual/views/memories/synchronized_viewer.view.dart';

class MemoriesView extends StatefulWidget {
  const MemoriesView({super.key});

  @override
  State<MemoriesView> createState() => MemoriesViewState();
}

class MemoriesViewState extends State<MemoriesView>
    with AutomaticKeepAliveClientMixin<MemoriesView> {
  late final MemoriesService _service;
  final ValueNotifier<String?> _activeMediaIdNotifier = ValueNotifier(null);
  final ScrollController _scrollController = ScrollController();

  /// Grid tiles by media id, to measure where a built tile really is.
  final Map<String, GlobalKey> _tileKeys = {};
  bool _isViewingFlashback = false;

  final Set<String> _selectedMediaIds = {};
  bool _filterFavoritesOnly = false;
  bool get _selectionMode => _selectedMediaIds.isNotEmpty;

  bool _isUsageLimitReached = false;

  @override
  void initState() {
    super.initState();
    _service = MemoriesService();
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

  void _onLongPressItem(String mediaId) {
    setState(() {
      _selectedMediaIds.add(mediaId);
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PopScope<Object?>(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectionMode) {
          setState(_selectedMediaIds.clear);
        }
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
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.photo_library_outlined,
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
                          child: CustomScrollView(
                            controller: _scrollController,
                            physics: const BouncingScrollPhysics(),
                            slivers: [
                              SliverAppBar(
                                leading: _selectionMode
                                    ? IconButton(
                                        icon: const Icon(Icons.arrow_back),
                                        onPressed: () =>
                                            setState(_selectedMediaIds.clear),
                                      )
                                    : null,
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
                                    ? [
                                        IconButton(
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                          onPressed: _batchDelete,
                                        ),
                                        Builder(
                                          builder: (context) {
                                            final visibleCount =
                                                _filterFavoritesOnly
                                                ? state.galleryItems
                                                      .where(
                                                        (e) => e
                                                            .mediaService
                                                            .mediaFile
                                                            .isFavorite,
                                                      )
                                                      .length
                                                : state.galleryItems.length;
                                            final areAllSelected =
                                                visibleCount > 0 &&
                                                _selectedMediaIds.length >=
                                                    visibleCount;

                                            return MemoriesSelectionMenuComp(
                                              areAllSelected: areAllSelected,
                                              onSelectAll: _selectAll,
                                              onExport: _batchExport,
                                              onFavorite: _batchFavorite,
                                              onDeleteCompletely: () =>
                                                  _batchDelete(
                                                    forceDeleteCompletely: true,
                                                  ),
                                              onDeleteLocally: () =>
                                                  _batchDelete(
                                                    forceDeleteCompletely:
                                                        false,
                                                  ),
                                            );
                                          },
                                        ),
                                      ]
                                    : [
                                        if (state.isLoading)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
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
                                                    value:
                                                        state.migrationProgress,
                                                    strokeWidth: 2.5,
                                                    valueColor:
                                                        AlwaysStoppedAnimation(
                                                          context.color.primary,
                                                        ),
                                                    backgroundColor: context
                                                        .color
                                                        .primary
                                                        .withValues(alpha: 0.2),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        IconButton(
                                          icon: Icon(
                                            _filterFavoritesOnly
                                                ? Icons.favorite
                                                : Icons.favorite_border,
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
                                          icon: const Icon(
                                            Icons.location_on_outlined,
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
                                          icon: const Icon(
                                            Icons.settings_outlined,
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
                                        onLongPress: () =>
                                            _onLongPressItem(mediaId),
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

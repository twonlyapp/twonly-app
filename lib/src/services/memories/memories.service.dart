import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:intl/intl.dart';
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/contacts/table.dart' as db_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_flashbacks.model.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/keyvalue.dart';
import 'package:twonly/src/utils/log.dart';

class MemoriesState {
  const MemoriesState({
    required this.filesToMigrate,
    required this.totalFilesToMigrate,
    required this.galleryItems,
    required this.months,
    required this.orderedByMonth,
    required this.flashbacks,
  });

  final int filesToMigrate;
  final int totalFilesToMigrate;
  final List<MemoryItem> galleryItems;
  final List<String> months;
  final Map<String, List<int>> orderedByMonth;
  final MemoryFlashbacks flashbacks;

  bool get isLoading => filesToMigrate > 0;
  double get migrationProgress => totalFilesToMigrate > 0
      ? (totalFilesToMigrate - filesToMigrate) / totalFilesToMigrate
      : 0;
  bool get isEmpty => galleryItems.isEmpty && filesToMigrate == 0;

  MemoriesState copyWith({
    int? filesToMigrate,
    int? totalFilesToMigrate,
    List<MemoryItem>? galleryItems,
    List<String>? months,
    Map<String, List<int>>? orderedByMonth,
    MemoryFlashbacks? flashbacks,
  }) {
    return MemoriesState(
      filesToMigrate: filesToMigrate ?? this.filesToMigrate,
      totalFilesToMigrate: totalFilesToMigrate ?? this.totalFilesToMigrate,
      galleryItems: galleryItems ?? this.galleryItems,
      months: months ?? this.months,
      orderedByMonth: orderedByMonth ?? this.orderedByMonth,
      flashbacks: flashbacks ?? this.flashbacks,
    );
  }
}

class MemoriesService {
  /// Only the Memories tab honors the setting that hides what is saved in a
  /// chat. Pickers always offer the whole library.
  MemoriesService({bool isMemoriesTab = false}) {
    if (isMemoriesTab) {
      _excludesSavedInChats = userService.currentUser.hideChatMemories;
      _userSubscription = userService.onUserUpdated.listen(
        (_) => unawaited(_onUserUpdated()),
      );
    }
    _currentState = _cachedStates[_excludesSavedInChats] ?? _currentState;
    unawaited(_initAsync());
  }

  /// Keyed by whether what is saved in chats was left out.
  static final Map<bool, MemoriesState> _cachedStates = {};

  static String _cacheKey({required bool excludesSavedInChats}) =>
      excludesSavedInChats ? 'memories_cache_outside_chats' : 'memories_cache';

  bool _excludesSavedInChats = false;
  StreamSubscription<void>? _userSubscription;

  Future<void> _onUserUpdated() async {
    final excludes = userService.currentUser.hideChatMemories;
    if (_disposed || excludes == _excludesSavedInChats) return;
    _excludesSavedInChats = excludes;
    _pendingMediaFiles = null;
    await _subscribe();
  }

  static Future<void> deleteMemory(
    MediaFileService media, {
    required bool completely,
  }) async {
    final file = media.mediaFile;
    if (completely) {
      if (file.cloudState != CloudState.none) {
        try {
          await RustApi.deleteMemory(mediaId: file.mediaId);
        } catch (error) {
          // This endpoint returns Unknown (0) when the cloud row is already
          // absent, for example after a subscription expired. Deletion is
          // already complete there; other failures still need to be shown.
          if (!RegExp(r'API error code 0\b').hasMatch(error.toString())) {
            rethrow;
          }
        }
      }
      await media.fullMediaRemoval();
      await rust_mediafiles.deleteMediaFile(
        id: file.mediaId,
        transaction: currentDatabaseSession(),
      );
    } else {
      if (media.storedPath.existsSync()) {
        await media.storedPath.delete();
      }
      // With a cloud copy it stays a memory: `stored` means the user kept it,
      // and a stored row whose file is gone is what makes it cloud only.
      // Clearing the flag would let story cleanup delete the row and hide it
      // from the cloud-only count. Without a cloud copy nothing is left to
      // keep. Either way the write fires the watchers, so the gallery picks
      // up the missing file.
      await rust_mediafiles.updateMediaFiles(
        id: file.mediaId,
        patch: MediaFilePatch(
          stored: file.cloudState == CloudState.uploaded,
        ),
        transaction: currentDatabaseSession(),
      );
    }
  }

  /// Media this run has already asked Rust to render a preview for. Every write
  /// Rust makes re-fires the stream below, so without this the remaining items
  /// would be requested again on every emission.
  static final Set<String> _thumbnailRequests = {};

  final _stateController = StreamController<MemoriesState>.broadcast();
  Stream<MemoriesState> get watchState => _stateController.stream;

  MemoriesState _currentState = const MemoriesState(
    filesToMigrate: 0,
    totalFilesToMigrate: 0,
    galleryItems: [],
    months: [],
    orderedByMonth: {},
    flashbacks: MemoryFlashbacks(
      period: MemoryFlashbackPeriod.months,
      items: {},
    ),
  );

  MemoriesState get currentState => _currentState;

  StreamSubscription<List<MediaFile>>? _dbSubscription;

  /// One recompute walks the whole library: every message that references it,
  /// every contact, a sort, and a cache write. Every write Rust makes to
  /// `media_files` invalidates the query behind it, so a backfill touching a
  /// few hundred rows would pay for all of that a few hundred times over on the
  /// UI isolate.
  static const _minRecomputeGap = Duration(milliseconds: 250);
  Timer? _recomputeThrottle;
  DateTime? _lastRecomputeAt;
  List<MediaFile>? _pendingMediaFiles;
  bool _processingMediaFiles = false;
  bool _disposed = false;
  final _cancelSnapshotReads = <void Function()>{};

  /// Watches wait through native pool suspension/reopen. A command can instead
  /// be interrupted after acquiring its transaction when the app backgrounds.
  Future<T?> _readSnapshot<T>(
    Stream<T> Function(DatabaseWatch) create,
  ) async {
    if (_disposed) return null;
    final result = Completer<T?>();
    final subscription = watchRustDatabase(create).listen(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
      onDone: () {
        if (!result.isCompleted) result.complete(null);
      },
    );
    void cancel() {
      if (!result.isCompleted) result.complete(null);
    }

    _cancelSnapshotReads.add(cancel);
    try {
      return await result.future;
    } finally {
      _cancelSnapshotReads.remove(cancel);
      await subscription.cancel();
    }
  }

  /// Instantly pre-warms the gallery state from disk cache during app loading
  static Future<void> prewarmCache() async {
    try {
      final excludes = userService.currentUser.hideChatMemories;
      final data = await KeyValueStore.get(
        _cacheKey(excludesSavedInChats: excludes),
      );
      if (data != null && data['items'] is List) {
        final itemList = data['items'] as List;
        if (itemList.isEmpty) return;

        final mediaIds = itemList
            .map((e) => (e as Map<String, dynamic>)['mediaId'] as String?)
            .whereType<String>()
            .toList();

        final mediaFiles = await rust_mediafiles.listMediaFiles(
          input: db_mediafiles.MediaQuery(
            filter: db_mediafiles.MediaFilter.ids,
            ids: mediaIds.toList(),
          ),
          transaction: currentDatabaseSession(),
        );

        final allContacts = await rust_contacts.listContacts(
          input: db_contacts.ContactQuery(
            filter: db_contacts.ContactFilter.all,
            ids: Int64List(0),
          ),
          transaction: currentDatabaseSession(),
        );
        final contactMap = {for (final c in allContacts) c.userId: c};
        final mediaIdToSender = <String, Contact?>{};

        for (final itemJson in itemList) {
          final map = itemJson as Map<String, dynamic>;
          final mediaId = map['mediaId'] as String?;
          final senderUserId = map['senderUserId'] as int?;
          if (mediaId == null) continue;

          mediaIdToSender[mediaId] = senderUserId != null
              ? contactMap[senderUserId]
              : null;
        }

        _cachedStates[excludes] = _computeState(
          mediaFiles: mediaFiles,
          mediaIdToSender: mediaIdToSender,
        );
      }
    } catch (error, stackTrace) {
      // This is an optional startup optimization; the live library watch
      // builds the state normally when the cache is unavailable.
      Log.warn('Could not prewarm memories cache', error, stackTrace);
    }
  }

  static MemoriesState _computeState({
    required List<MediaFile> mediaFiles,
    required Map<String, Contact?> mediaIdToSender,
    int filesToMigrate = 0,
  }) {
    final now = clock.now();
    final tempGalleryItems = <MemoryItem>[];

    for (final mediaFile in mediaFiles) {
      final mediaService = MediaFileService(mediaFile);
      if (!mediaService.imagePreviewAvailable) continue;

      final senderContact = mediaIdToSender[mediaFile.mediaId];
      final item = MemoryItem(
        mediaService: mediaService,
        messages: [],
        sender: senderContact,
      );

      tempGalleryItems.add(item);
    }

    // Sort descending by creation date
    tempGalleryItems.sort(
      (a, b) => b.mediaService.mediaFile.createdAt.compareTo(
        a.mediaService.mediaFile.createdAt,
      ),
    );

    final tempOrderedByMonth = <String, List<int>>{};
    final tempMonths = <String>[];
    var lastMonth = '';

    for (var i = 0; i < tempGalleryItems.length; i++) {
      final mFile = tempGalleryItems[i].mediaService.mediaFile;
      final month =
          mFile.createdAtMonth ??
          DateFormat('MMMM yyyy').format(mFile.createdAt);
      if (lastMonth != month) {
        lastMonth = month;
        tempMonths.add(month);
      }
      tempOrderedByMonth.putIfAbsent(month, () => []).add(i);
    }

    return MemoriesState(
      filesToMigrate: filesToMigrate,
      totalFilesToMigrate:
          filesToMigrate, // Reset total when computing new state? No, keep existing total if migrating.
      galleryItems: tempGalleryItems,
      months: tempMonths,
      orderedByMonth: tempOrderedByMonth,
      flashbacks: MemoryFlashbacks.fromItems(tempGalleryItems, now: now),
    );
  }

  Future<void> _subscribe() async {
    final previous = _dbSubscription;
    _dbSubscription = null;
    await previous?.cancel();
    // Another change of the setting may have subscribed in the meantime.
    if (_disposed || _dbSubscription != null) return;
    final excludes = _excludesSavedInChats;
    _dbSubscription =
        watchRustDatabase(
          (control) => rust_mediafiles
              .watchMediaFiles(
                input: db_mediafiles.MediaQuery(
                  filter: db_mediafiles.MediaFilter.stored,
                  excludeSavedInChats: excludes,
                ),
                control: control,
              )
              .map(orderedMediaFiles),
        ).listen(
          _onMediaFilesChanged,
        );
  }

  Future<void> _initAsync() async {
    try {
      if (_disposed) return;
      // Start DB subscription first so files with existing thumbnails are shown immediately.
      await _subscribe();
      if (_disposed) return;

      final pendingFiles = await _readSnapshot(
        (control) => rust_mediafiles
            .watchMediaFiles(
              input: const db_mediafiles.MediaQuery(
                filter: db_mediafiles.MediaFilter.pendingMigration,
              ),
              control: control,
            )
            .map(orderedMediaFiles),
      );

      if (_disposed || pendingFiles == null) return;
      if (pendingFiles.isNotEmpty) {
        _currentState = _currentState.copyWith(
          filesToMigrate: pendingFiles.length,
          totalFilesToMigrate: pendingFiles.length,
        );
        _notifyState();

        // Run the multi-step background migration process asynchronously.
        unawaited(_processMigrationQueue(pendingFiles));
      }
    } catch (e) {
      Log.error('Error initializing MemoriesService: $e');
    }
  }

  /// Migration steps are idempotent. A foreground pool closing midway through
  /// a step leaves it pending, so wait for a lifecycle-aware snapshot and retry
  /// the same file instead of reporting every remaining file as broken.
  Future<bool> _completeMigrationStep(
    Future<void> Function() action,
    String description,
  ) async {
    while (!_disposed) {
      try {
        await action();
        return !_disposed;
      } catch (error, stackTrace) {
        if (!isBackgroundCancellation(error)) {
          Log.error(description, error: error, stackTrace: stackTrace);
          return !_disposed;
        }
        Log.info('Memories migration paused until the database reopens');
        final ready = await _readSnapshot(
          (control) => rust_mediafiles.watchMediaFiles(
            input: const db_mediafiles.MediaQuery(
              filter: db_mediafiles.MediaFilter.pendingMigration,
            ),
            control: control,
          ),
        );
        if (ready == null) return false;
      }
    }
    return false;
  }

  Future<void> _processMigrationQueue(List<MediaFile> pendingFiles) async {
    try {
      // Phase 1: Create thumbnails first so files can be shown in the
      // gallery immediately, without waiting for heavier operations.
      for (final mediaFile in pendingFiles) {
        final completed = await _completeMigrationStep(() async {
          final mediaService = MediaFileService(mediaFile);

          if (!mediaService.mediaFile.hasThumbnail) {
            if (mediaService.thumbnailPath.existsSync() &&
                mediaService.thumbnailPath.lengthSync() > 0) {
              await rust_mediafiles.updateMediaFiles(
                id: mediaFile.mediaId,
                patch: const MediaFilePatch(hasThumbnail: true),
                transaction: currentDatabaseSession(),
              );
            } else if (mediaFile.type != MediaType.audio) {
              await mediaService.createThumbnail();
            }
          }
        }, 'Error creating thumbnail for ${mediaFile.mediaId}');
        if (!completed) return;
        _updateMigrationCount(_currentState.filesToMigrate - 1);
      }

      _updateMigrationCount(0);

      // Phase 2: Background — hash, crop analysis, size calculation.
      // Each DB write here fires the stream subscription above, keeping
      // the gallery state fresh without a separate notification step.
      _dbSubscription?.pause();
      try {
        await _backgroundProcessPendingFiles(pendingFiles);
      } finally {
        _dbSubscription?.resume();
      }
    } catch (e) {
      Log.error('Error in background migration queue: $e');
    }
  }

  Future<void> _backgroundProcessPendingFiles(
    List<MediaFile> pendingFiles,
  ) async {
    for (final mediaFile in pendingFiles) {
      final completed = await _completeMigrationStep(() async {
        final mediaService = MediaFileService(mediaFile);

        if (mediaService.mediaFile.storedFileHash == null) {
          await mediaService.refreshStoredMetadata();
        }

        if (!mediaService.mediaFile.hasCropAnalyzed) {
          await mediaService.cropTransparentBorders();
        }

        if (mediaService.mediaFile.sizeInBytes == null) {
          await mediaService.refreshStoredMetadata();
        }

        // Rust hashes the thumbnail, rendering it from the stored file first
        // when it is missing. A memory that is only in the cloud gets its hash
        // once the gallery downloads its preview.
        if (mediaService.mediaFile.blurhash == null &&
            mediaService.mediaFile.type != MediaType.audio) {
          await mediaService.createThumbnail();
        }
      }, 'Error in background processing of ${mediaFile.mediaId}');
      if (!completed) return;
    }
  }

  /// Collapses a burst of row changes into one recompute, always running the
  /// most recent batch so nothing is dropped.
  void _onMediaFilesChanged(List<MediaFile> mediaFiles) {
    if (_disposed) return;
    _pendingMediaFiles = mediaFiles;
    _scheduleRecompute();
  }

  void _scheduleRecompute() {
    if (_disposed ||
        _processingMediaFiles ||
        (_recomputeThrottle?.isActive ?? false)) {
      return;
    }

    final since = _lastRecomputeAt == null
        ? null
        : clock.now().difference(_lastRecomputeAt!);
    final wait = since == null || since >= _minRecomputeGap
        ? Duration.zero
        : _minRecomputeGap - since;

    _recomputeThrottle = Timer(wait, () {
      final pending = _pendingMediaFiles;
      _pendingMediaFiles = null;
      if (pending == null) return;
      _lastRecomputeAt = clock.now();
      _processingMediaFiles = true;
      unawaited(
        _processMediaFilesStream(pending).whenComplete(() {
          _processingMediaFiles = false;
          if (_pendingMediaFiles != null) _scheduleRecompute();
        }),
      );
    });
  }

  Future<void> _processMediaFilesStream(List<MediaFile> mediaFiles) async {
    final excludes = _excludesSavedInChats;
    try {
      final mediaIds = mediaFiles.map((m) => m.mediaId).toList();
      final allMessages = await _readSnapshot(
        (control) => rust_messages.watchMessages(
          input: db_messages.MessageQuery(
            filter: db_messages.MessageFilter.mediaIds,
            ids: mediaIds.toList(),
            nowMs: clock.now().millisecondsSinceEpoch,
          ),
          control: control,
        ),
      );
      if (_disposed || allMessages == null || _pendingMediaFiles != null) {
        return;
      }
      final allContacts = await _readSnapshot(
        (control) => rust_contacts.watchContacts(
          input: db_contacts.ContactQuery(
            filter: db_contacts.ContactFilter.all,
            ids: Int64List(0),
          ),
          control: control,
        ),
      );
      if (_disposed || allContacts == null || _pendingMediaFiles != null) {
        return;
      }

      final contactMap = {for (final c in allContacts) c.userId: c};
      final mediaIdToSenderContact = <String, Contact>{};

      for (final msg in allMessages) {
        if (msg.mediaId != null && msg.senderId != null) {
          final contact = contactMap[msg.senderId];
          if (contact != null) {
            mediaIdToSenderContact[msg.mediaId!] = contact;
          }
        }
      }

      // The setting changed while this was loading.
      if (excludes != _excludesSavedInChats) return;

      final newState = _computeState(
        mediaFiles: mediaFiles,
        mediaIdToSender: mediaIdToSenderContact,
        filesToMigrate: _currentState.filesToMigrate,
      ).copyWith(totalFilesToMigrate: _currentState.totalFilesToMigrate);

      for (final item in newState.galleryItems) {
        final mediaFile = item.mediaService.mediaFile;
        if (!mediaFile.hasThumbnail &&
            mediaFile.type != MediaType.audio &&
            item.mediaService.storedPath.existsSync() &&
            _thumbnailRequests.add(mediaFile.mediaId)) {
          unawaited(item.mediaService.createThumbnail());
        }
      }

      _cachedStates[excludes] = newState;
      _updateState(newState);

      // Persist to KeyValueStore cache asynchronously
      final cacheList = newState.galleryItems
          .map(
            (item) => {
              'mediaId': item.mediaService.mediaFile.mediaId,
              'senderUserId': item.sender?.userId,
            },
          )
          .toList();
      unawaited(
        KeyValueStore.put(
          _cacheKey(excludesSavedInChats: excludes),
          {'items': cacheList},
        ),
      );
    } catch (error, stackTrace) {
      if (_disposed) return;
      Log.error(
        'Error processing media files stream in MemoriesService',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _updateState(MemoriesState newState) {
    _currentState = newState;
    _notifyState();
  }

  void _updateMigrationCount(int filesToMigrate) {
    _currentState = _currentState.copyWith(filesToMigrate: filesToMigrate);
    _notifyState();
  }

  void _notifyState() {
    if (!_stateController.isClosed) {
      _stateController.add(_currentState);
    }
  }

  void dispose() {
    _disposed = true;
    for (final cancel in _cancelSnapshotReads.toList()) {
      cancel();
    }
    _recomputeThrottle?.cancel();
    _dbSubscription?.cancel();
    _userSubscription?.cancel();
    _stateController.close();
  }
}

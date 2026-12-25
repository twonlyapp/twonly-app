import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/bridge/database/stories.dart' as rust_stories;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart' as db_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart'
    as pb;
import 'package:twonly/src/services/mediafiles/media_download_policy.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/own_story_messages.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/mutex.dart';
import 'package:twonly/src/utils/screen_protection.dart';
import 'package:twonly/src/visual/components/drag_to_dismiss.comp.dart';
import 'package:twonly/src/visual/components/mention_editing_controller.dart';
import 'package:twonly/src/visual/helpers/media_view_sizing.helper.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/camera/camera_send_to.view.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/additional_message_content.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/keyboard_dismiss_observer.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_content_renderer.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_viewer_bottom_navigation.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/media_viewer_message_input.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/own_story_bottom_bar.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/photo_location_overlay.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/reaction_buttons.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_expiry_timer.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_progress_bar.comp.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/twonly_present_overlay.comp.dart';
import 'package:video_player/video_player.dart';

/// What a story viewer plays: one contact's active story, or the user's own.
class StorySource {
  const StorySource.contact(int this.contactId, {this.initialMediaId})
    : own = false,
      messages = null;
  const StorySource.own({this.initialMediaId})
    : contactId = null,
      own = true,
      messages = null;
  const StorySource.map(this.messages, {this.initialMediaId})
    : contactId = null,
      own = false;

  final int? contactId;
  final bool own;
  final List<StoredMessage>? messages;

  /// The item to start at. Without one a contact's story starts at the first
  /// item not seen yet, and the user's own story at its oldest item.
  final String? initialMediaId;
}

/// Opens the viewer at once, without the sliding page transition: the media
/// is ready by the time it would have finished, so the slide only delayed it.
/// Closing is just as immediate. The route is not opaque, so the screen below
/// shows through while the user drags the viewer down to close it.
Route<T> mediaViewerRoute<T>(Widget viewer) => PageRouteBuilder<T>(
  opaque: false,
  transitionDuration: Duration.zero,
  reverseTransitionDuration: Duration.zero,
  pageBuilder: (_, _, _) => viewer,
);

/// [mediaViewerRoute] for the router.
Page<void> mediaViewerPage(LocalKey key, Widget viewer) =>
    CustomTransitionPage<void>(
      key: key,
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      transitionsBuilder: (_, _, _, child) => child,
      child: viewer,
    );

class MediaViewerView extends StatefulWidget {
  const MediaViewerView(Group this.group, {super.key, this.initialMessage})
    : story = null;

  /// Plays a story instead of a chat's unopened media. Items replay until
  /// they expire, so nothing here is removed after it was shown.
  const MediaViewerView.story(StorySource this.story, {super.key})
    : group = null,
      initialMessage = null;

  final Group? group;

  final StoredMessage? initialMessage;
  final StorySource? story;
  @override
  State<MediaViewerView> createState() => _MediaViewerViewState();
}

class _MediaViewerViewState extends State<MediaViewerView>
    with WidgetsBindingObserver {
  Timer? nextMediaTimer;
  Timer? progressTimer;
  final StoryExpiryTimer _storyExpiryTimer = StoryExpiryTimer();

  bool showShortReactions = false;
  double mediaViewerDistanceFromBottom = 0;

  // current image related
  VideoPlayerController? videoController;

  VoidCallback? _videoListener;

  MediaFileService? currentMedia;
  StoredMessage? currentMessage;

  DateTime? canBeSeenUntil;
  final ValueNotifier<double> progress = ValueNotifier(0);
  bool showSendTextMessageInput = false;
  DateTime? _lastTimeInputClosed;
  final GlobalKey mediaWidgetKey = GlobalKey();

  bool imageSaved = false;
  bool imageSaving = false;
  bool displayTwonlyPresent = false;
  bool _showDownloadingLoader = false;
  bool _mediaZoomed = false;
  bool _mediaLoadDeferred = false;
  bool _videoPlaybackFailed = false;
  int _mediaLoadGeneration = 0;
  late String _currentMediaSender;
  final emojiKey = GlobalKey<EmojiFloatWidgetState>();

  StreamSubscription<MediaFile?>? downloadStateListener;

  List<StoredMessage> allMediaFiles = [];

  /// How many items the story had when it was opened, including those
  /// before the one it started at.
  int _storyItemCount = 0;

  /// Which of them shows now: those not shown yet are left in
  /// [allMediaFiles].
  int get _storyItemIndex => _storyItemCount - allMediaFiles.length - 1;
  StreamSubscription<List<StoredMessage>>? _subscription;
  final textMessageController = MentionEditingController();
  final _textMessageFocus = FocusNode();

  /// The reply input's height, so the reactions can sit on top of it.
  double _replyInputHeight = 0;

  final HashSet<String> _alreadyOpenedMediaIds = HashSet();
  final Set<String> _preloadingStoryMediaIds = {};
  Set<String> _upcomingStoryMediaIds = {};
  int _storyPreloadGeneration = 0;

  bool _isTransitioning = false;
  bool _advanceDeferred = false;

  /// The chat replies go to. For a contact's story it is the direct chat the
  /// story rows are filed under, looked up once the story is loaded.
  Group? _group;

  /// Started as the viewer opens, so it runs alongside the database reads
  /// instead of after them. Media is only shown once it completed.
  late final Future<void> _screenProtection;

  bool get _isStory => widget.story != null;
  bool get _isOwnStory => widget.story?.own ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _group = widget.group;
    _currentMediaSender = widget.group?.groupName ?? '';
    _screenProtection = _protectScreen();

    if (_isStory) {
      unawaited(_loadStory());
      return;
    }

    if (widget.initialMessage != null &&
        !widget.initialMessage!.isWidgetMedia) {
      allMediaFiles = [widget.initialMessage!];
    }

    listenForUnopenedMedia(true);
  }

  @override
  void dispose() {
    _mediaLoadGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    nextMediaTimer?.cancel();
    progressTimer?.cancel();
    _storyExpiryTimer.cancel();
    _subscription?.cancel();
    downloadStateListener?.cancel();
    progress.dispose();

    // Only once turning it on finished, or that could land afterwards and
    // leave screenshots blocked outside the viewer.
    unawaited(
      _screenProtection.whenComplete(ScreenProtection.disable),
    );

    _disposeVideoController();

    // Persist draft message on close
    final draftText = textMessageController.messageText;
    if (!_isStory) {
      unawaitedRustCall(
        rust_groups.updateGroup(
          id: widget.group!.groupId,
          patch: GroupPatch(
            draftMessage: NullableText(
              value: draftText.isEmpty ? null : draftText,
            ),
          ),
          transaction: currentDatabaseSession(),
        ),
        'Persist media viewer draft',
      );
    }
    textMessageController.dispose();
    _textMessageFocus.dispose();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _advanceDeferred) {
      _advanceDeferred = false;
      unawaitedRustCall(advanceToNextMediaOrExit(), 'Resume media advance');
      return;
    }
    if (state == AppLifecycleState.resumed &&
        _mediaLoadDeferred &&
        allMediaFiles.isNotEmpty) {
      _mediaLoadDeferred = false;
      unawaitedRustCall(
        loadAndDownloadCurrentMedia(showTwonly: displayTwonlyPresent),
        'Resume media loading',
      );
    }
  }

  static Future<void> _protectScreen() async {
    try {
      await ScreenProtection.enable();
    } catch (e) {
      Log.error(e);
    }
  }

  void _disposeVideoController() {
    final listener = _videoListener;
    final controller = videoController;
    _videoListener = null;
    videoController = null;
    if (listener != null) {
      controller?.removeListener(listener);
    }
    if (controller != null) {
      unawaitedRustCall(controller.dispose(), 'Dispose media video');
    }
  }

  final Mutex _messageUpdateLock = Mutex();

  /// A story is a fixed playlist: its items are all there when it is opened,
  /// and new ones show up the next time it is.
  Future<void> _loadStory() async {
    final story = widget.story!;
    final now = clock.now();
    var playlist = <StoredMessage>[];
    var start = 0;
    if (story.messages != null) {
      playlist = story.messages!
          .where(
            (message) =>
                message.isStory &&
                !message.isDeletedFromSender &&
                messageStoryDeadline(message).isAfter(now),
          )
          .toList();
    } else if (story.own) {
      final items = await (() {
        final cutoff =
            clock.now().subtract(maxStoryLifetime).millisecondsSinceEpoch ~/
            1000;
        return watchRustDatabase(
          (control) => rust_stories
              .watchOwnStories(cutoff: cutoff, control: control)
              .map(ownStoryItems),
        );
      })().first;
      playlist = await ownStoryMessages(
        items.where((item) => item.isActiveAt(now)).toList(),
      );
      if (mounted) _currentMediaSender = context.lang.storyMine;
    } else {
      final contactId = story.contactId!;
      playlist =
          receivedStoryItems(
                await rust_stories.getReceivedStories(
                  contact: contactId,
                  cutoff:
                      clock
                          .now()
                          .subtract(maxStoryLifetime)
                          .millisecondsSinceEpoch ~/
                      1000,
                  transaction: currentDatabaseSession(),
                ),
              )
              .where((item) => item.isActiveAt(now))
              .map((item) => item.message)
              .toList();
      start = playlist.indexWhere((message) => message.openedAt == null);
      if (start < 0) start = 0;
      final contact = await rust_contacts.getContact(
        id: contactId,
        transaction: currentDatabaseSession(),
      );
      if (contact != null) _currentMediaSender = getContactDisplayName(contact);
      if (playlist.isNotEmpty) {
        _group = await rust_groups.getGroup(
          id: playlist.first.groupId,
          transaction: currentDatabaseSession(),
        );
      }
    }
    final initial = story.initialMediaId;
    if (initial != null) {
      final index = playlist.indexWhere((m) => m.mediaId == initial);
      if (index >= 0) start = index;
    }
    if (!mounted) return;
    setState(() {
      _storyItemCount = playlist.length;
      allMediaFiles = playlist.isEmpty ? [] : playlist.sublist(start);
    });
    await loadAndDownloadCurrentMedia();
  }

  Future<void> listenForUnopenedMedia(bool firstRun) async {
    _subscription =
        watchRustDatabase(
          (control) => rust_messages.watchMessages(
            input: db_messages.MessageQuery(
              filter: db_messages.MessageFilter.mediaUnopened,
              groupId: widget.group!.groupId,
              nowMs: clock.now().millisecondsSinceEpoch,
            ),
            control: control,
          ),
        ).listen((
          messages,
        ) async {
          await _messageUpdateLock.protect(() async {
            for (final msg in messages) {
              if (msg.isWidgetMedia) {
                continue;
              }
              if (_alreadyOpenedMediaIds.contains(msg.mediaId)) {
                continue;
              }
              if (msg.mediaId == null) {
                continue;
              }

              if (msg.mediaId == currentMedia?.mediaFile.mediaId) {
                // The update of the current Media in case of a download is done in loadAndDownloadCurrentMedia
                continue;
              }

              /// If the messages was already there just replace it and go to the next...

              final index = allMediaFiles.indexWhere(
                (m) => m.messageId == msg.messageId,
              );

              if (index >= 1) {
                allMediaFiles[index] = msg;
              } else if (index == -1) {
                // If the message does not exist, add it
                allMediaFiles.add(msg);
              }
            }
            if (allMediaFiles.length > 1) {
              if (widget.initialMessage == null &&
                  currentMedia == null &&
                  !_showDownloadingLoader) {
                allMediaFiles.sort(
                  (a, b) => a.createdAt.compareTo(b.createdAt),
                );
              } else {
                final upcoming = allMediaFiles.sublist(1)
                  ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
                allMediaFiles = [allMediaFiles.first, ...upcoming];
              }
            }
            if (mounted) setState(() {});
            if (firstRun) {
              firstRun = false;
              await loadAndDownloadCurrentMedia();
            }
          });
        });
  }

  Future<void> advanceToNextMediaOrExit() async {
    if (!mounted || _isTransitioning) return;
    _advanceDeferred = false;
    _isTransitioning = true;

    try {
      /// Remove the current media file in case it is not set to unlimited.
      /// A story replays until it expires, whatever the file says.
      if (currentMedia != null && !_isStory) {
        if (!imageSaved &&
            currentMedia!.mediaFile.displayLimitInMilliseconds != null) {
          await currentMedia!.fullMediaRemoval();
        }
      }

      _disposeVideoController();

      if (!mounted) return;

      nextMediaTimer?.cancel();
      progressTimer?.cancel();
      _storyExpiryTimer.cancel();

      if (allMediaFiles.isEmpty && _isStory) {
        if (mounted) Navigator.pop(context);
      } else if (allMediaFiles.isEmpty) {
        final group = await rust_groups.getGroup(
          id: widget.group!.groupId,
          transaction: currentDatabaseSession(),
        );
        if (mounted) {
          if (group != null &&
              group.draftMessage != null &&
              group.draftMessage != '') {
            context.replace(
              Routes.chatsMessages(group.groupId),
              extra: group,
            );
          } else {
            Navigator.pop(context);
          }
        }
      } else {
        await loadAndDownloadCurrentMedia();
      }
    } catch (error) {
      if (!isBackgroundCancellation(error)) rethrow;
      _advanceDeferred = true;
      nextMediaTimer?.cancel();
      progressTimer?.cancel();
      _storyExpiryTimer.cancel();
      Log.info('Media advance deferred until the app resumes');
    } finally {
      if (mounted) _isTransitioning = false;
    }
  }

  /// Decode only the next two items at full size, using the same FileImage
  /// cache as the renderer. Downloads alone do not warm that cache, and the
  /// small images in the story bubbles use a different, resized cache entry.
  Future<void> _preloadUpcomingStoryImages() async {
    final generation = ++_storyPreloadGeneration;
    final ids = allMediaFiles
        .skip(1)
        .take(2)
        .map((message) => message.mediaId)
        .nonNulls
        .toList();
    _upcomingStoryMediaIds = ids.toSet();
    if (ids.isEmpty) return;
    try {
      final files = await rust_mediafiles.listMediaFiles(
        input: db_mediafiles.MediaQuery(
          filter: db_mediafiles.MediaFilter.ids,
          ids: ids,
        ),
        transaction: currentDatabaseSession(),
      );
      if (!mounted || generation != _storyPreloadGeneration) return;
      for (final file in files) {
        if (file.requiresAuthentication ||
            (file.type != MediaType.image && file.type != MediaType.gif) ||
            !_preloadingStoryMediaIds.add(file.mediaId)) {
          continue;
        }
        final preload = _preloadStoryImage(file).whenComplete(() {
          _preloadingStoryMediaIds.remove(file.mediaId);
        });
        unawaited(preload);
      }
    } catch (error, stackTrace) {
      Log.warn('Could not preload story images', error, stackTrace);
    }
  }

  Future<void> _preloadStoryImage(MediaFile file) async {
    try {
      if (!_isOwnStory && file.downloadState != DownloadState.ready) {
        await startDownloadMedia(file, true);
        if (!mounted) return;
        final updated = await rust_mediafiles.getMediaFile(
          id: file.mediaId,
          transaction: currentDatabaseSession(),
        );
        if (updated == null || updated.downloadState != DownloadState.ready) {
          return;
        }
        file = updated;
      }
      if (!mounted || !_upcomingStoryMediaIds.contains(file.mediaId)) return;
      final path = MediaFileService(file).tempPath;
      if (!path.existsSync()) return;
      await precacheViewerImage(path, source: 'story viewer');
    } catch (error, stackTrace) {
      Log.warn('Could not preload story ${file.mediaId}', error, stackTrace);
    }
  }

  Future<void> loadAndDownloadCurrentMedia({bool showTwonly = false}) async {
    final generation = ++_mediaLoadGeneration;
    if (!mounted || !context.mounted) return;
    if (_isStory) {
      final now = clock.now();
      while (allMediaFiles.isNotEmpty &&
          !messageStoryDeadline(allMediaFiles.first).isAfter(now)) {
        allMediaFiles.removeAt(0);
      }
      if (allMediaFiles.isEmpty) {
        Navigator.pop(context);
        return;
      }
      _storyExpiryTimer.schedule(
        postedAt: allMediaFiles.first.createdAt,
        expiresAt: messageStoryDeadline(allMediaFiles.first),
        now: now,
        onExpired: () {
          if (mounted) unawaited(advanceToNextMediaOrExit());
        },
      );
      unawaited(_preloadUpcomingStoryImages());
    }
    if (allMediaFiles.isEmpty || allMediaFiles.first.mediaId == null) {
      return advanceToNextMediaOrExit();
    }

    await _screenProtection;

    if (!mounted) return;

    // Keep the visible story image while reading the next item's metadata.
    // Clearing it here flashes a loader even when that image is precached.
    final keepStoryImage =
        _isStory &&
        (currentMedia?.mediaFile.type == MediaType.image ||
            currentMedia?.mediaFile.type == MediaType.gif);
    setState(() {
      videoController = null;
      _videoPlaybackFailed = false;
      if (!keepStoryImage) {
        currentMedia = null;
        currentMessage = null;
      }
      canBeSeenUntil = null;
      imageSaving = false;
      imageSaved = false;
      _showDownloadingLoader = false;
      _mediaZoomed = false;
      // A story video counts down what is left to play, so it starts full.
      progress.value = _isStory ? 1 : 0;
      showSendTextMessageInput = false;
    });

    final stream = watchRustDatabase(
      (control) => rust_mediafiles
          .watchMediaFiles(
            input: db_mediafiles.MediaQuery(
              filter: db_mediafiles.MediaFilter.ids,
              ids: [allMediaFiles.first.mediaId!].toList(),
            ),
            control: control,
          )
          .map(orderedMediaFiles),
    ).map((rows) => rows.isEmpty ? null : rows.single);

    var downloadTriggered = false;
    final loadingMessage = allMediaFiles.first;
    final mediaId = loadingMessage.mediaId!;
    bool isCurrent() => mounted && generation == _mediaLoadGeneration;

    void deferUntilForeground() {
      _mediaLoadDeferred = true;
      // Initialization removes the queue head before its database awaits.
      // Preserve that item if shutdown interrupts those awaits.
      if (currentMessage?.messageId == loadingMessage.messageId &&
          !allMediaFiles.any((m) => m.messageId == loadingMessage.messageId)) {
        allMediaFiles.insert(0, loadingMessage);
        _alreadyOpenedMediaIds.remove(mediaId);
      }
    }

    await downloadStateListener?.cancel();
    if (!isCurrent()) return;
    downloadStateListener = stream.listen(
      (updated) async {
        if (!isCurrent()) return;
        try {
          if (updated == null) {
            // Media file record no longer exists — skip to next or exit rather
            // than leaving the screen permanently black with no content/loader.
            await downloadStateListener?.cancel();
            if (!isCurrent()) return;
            await advanceToNextMediaOrExit();
            return;
          }
          // The user's own story plays from the file they sent; there is
          // nothing to download.
          if (!_isOwnStory && updated.downloadState != DownloadState.ready) {
            setState(() {
              currentMedia = null;
              currentMessage = null;
              _showDownloadingLoader = true;
            });
            if (!downloadTriggered) {
              downloadTriggered = true;
              final mediaFile = await rust_mediafiles.getMediaFile(
                id: mediaId,
                transaction: currentDatabaseSession(),
              );
              if (!isCurrent()) return;
              if (mediaFile == null) {
                // DB record gone — skip to next or exit.
                await downloadStateListener?.cancel();
                if (!isCurrent()) return;
                await advanceToNextMediaOrExit();
                return;
              }
              await startDownloadMedia(mediaFile, true);
              if (!_isStory) {
                unawaitedRustCall(
                  tryDownloadAllMediaFiles(force: true),
                  'Download remaining media',
                );
              }
            }
            return;
          }

          await downloadStateListener?.cancel();
          if (!isCurrent()) return;
          await initializeAndDisplayCurrentMedia(
            showTwonly,
            mediaFile: updated,
          );
        } catch (error, stackTrace) {
          if (!isCurrent()) return;
          downloadTriggered = false;
          if (isBackgroundCancellation(error)) {
            deferUntilForeground();
            Log.info('Media loading deferred until foreground');
            return;
          }
          Log.error(
            'Could not load media',
            error: error,
            stackTrace: stackTrace,
          );
          if (isCurrent()) {
            unawaitedRustCall(
              advanceToNextMediaOrExit(),
              'Skip unavailable media',
            );
          }
        }
        // start downloading all the other possible missing media files.
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!isCurrent()) return;
        if (isBackgroundCancellation(error)) {
          deferUntilForeground();
          Log.info('Media subscription deferred until foreground');
        } else {
          Log.error(
            'Media subscription failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
      },
    );
  }

  Future<void> initializeAndDisplayCurrentMedia(
    bool showTwonly, {
    MediaFile? mediaFile,
  }) async {
    final generation = _mediaLoadGeneration;
    bool isCurrent() => mounted && generation == _mediaLoadGeneration;
    if (!mounted || allMediaFiles.isEmpty) return;
    final currentMediaLocal = mediaFile == null
        ? await MediaFileService.fromMediaId(allMediaFiles.first.mediaId!)
        : MediaFileService(mediaFile);
    if (currentMediaLocal == null || !isCurrent()) return;

    if (_isStory) {
      final file = currentMediaLocal.mediaFile;
      final cachedImage =
          (file.type == MediaType.image || file.type == MediaType.gif) &&
          isViewerImageCached(currentMediaLocal.tempPath);
      // The next image only needs decoding, which is no reason for the
      // loader: the screen stays empty for that moment.
      if (!cachedImage || file.requiresAuthentication) {
        setState(() {
          currentMedia = null;
          currentMessage = null;
        });
      }
    }

    if (currentMediaLocal.mediaFile.requiresAuthentication) {
      if (!showTwonly) {
        setState(() {
          displayTwonlyPresent = true;
          _showDownloadingLoader = false;
        });
        return;
      }

      if (!mounted) return;
      final isAuth = await authenticateUser(
        context.lang.mediaViewerAuthReason,
        force: false,
      );
      if (!isCurrent()) return;

      if (!isAuth) {
        await advanceToNextMediaOrExit();
        if (isCurrent()) {
          setState(() {
            displayTwonlyPresent = false;
          });
        }
        return;
      }
    }

    _alreadyOpenedMediaIds.add(allMediaFiles.first.mediaId!);
    currentMessage = allMediaFiles.removeAt(0);

    setState(() {
      displayTwonlyPresent = false;
    });

    // The name in the header can follow a moment later; the media should not
    // wait for it.
    final senderInfo = _updateSenderInfo();
    unawaitedRustCall(
      senderInfo.then((_) {
        if (isCurrent()) setState(() {});
      }),
      'Load media sender',
    );

    // Started before the media shows, as before, but no longer awaited: it
    // queues the receipt and clears the notifications in several database
    // writes, which can wait behind other writes such as running downloads.
    if (!_isStory) {
      unawaitedRustCall(
        _notifyMessageOpened(currentMediaLocal),
        'notifyMessageOpened',
      );
    }

    if (!currentMediaLocal.tempPath.existsSync()) {
      final mediaId = currentMediaLocal.mediaFile.mediaId;
      Log.warn('Temp media file not found for media ID: $mediaId');
      if (!_isOwnStory) {
        await RustApi.requestMediaReupload(mediaId: mediaId);
        if (!isCurrent()) return;
        final refreshed = await rust_mediafiles.getMediaFile(
          id: mediaId,
          transaction: currentDatabaseSession(),
        );
        if (!isCurrent()) return;
        // The sender was asked for the file again. Wait for its copy like for
        // any other download instead of skipping it: skipping left the media
        // missing, and every later visit asked the sender again.
        final message = currentMessage;
        if (refreshed?.downloadState == DownloadState.reuploadRequested &&
            message != null) {
          allMediaFiles.insert(0, message);
          _alreadyOpenedMediaIds.remove(mediaId);
          return loadAndDownloadCurrentMedia(showTwonly: showTwonly);
        }
      }
      return advanceToNextMediaOrExit();
    }

    if (_isStory &&
        (currentMediaLocal.mediaFile.type == MediaType.image ||
            currentMediaLocal.mediaFile.type == MediaType.gif)) {
      await precacheViewerImage(
        currentMediaLocal.tempPath,
        source: 'current story',
      );
      if (!isCurrent()) return;
    }

    // A story from the map also looks up the chat replies go to, which has to
    // be right before the reply field can show.
    if (widget.story?.messages != null) {
      await senderInfo;
      if (!isCurrent()) return;
    }

    // The server can now delete the encrypted bytes, as the user has successfully opened it.
    final downloadToken = currentMediaLocal.mediaFile.downloadToken;
    if (downloadToken != null) {
      Log.info(
        'Calling downloadDone for media ID: ${currentMediaLocal.mediaFile.mediaId}',
      );
      unawaitedRustCall(
        RustApi.downloadDone(token: downloadToken),
        'downloadDone',
      );
    }

    if (currentMediaLocal.mediaFile.type == MediaType.video) {
      await _setupVideoPlayer(currentMediaLocal);
    } else {
      _setupImageTimer(currentMediaLocal);
    }

    if (isCurrent()) {
      setState(() {
        currentMedia = currentMediaLocal;
        _showDownloadingLoader = false;
      });
      // Queueing the opened receipt and clearing notifications must not delay
      // displaying a story that is already on the device.
      if (_isStory) {
        unawaitedRustCall(
          _notifyMessageOpened(currentMediaLocal),
          'notifyStoryOpened',
        );
      }
    }
  }

  Future<void> _updateSenderInfo() async {
    if (widget.story?.messages != null && currentMessage != null) {
      final message = currentMessage!;
      final group = await rust_groups.getGroup(
        id: message.groupId,
        transaction: currentDatabaseSession(),
      );
      final sender = await rust_contacts.getContact(
        id: message.senderId!,
        transaction: currentDatabaseSession(),
      );
      if (mounted && currentMessage?.messageId == message.messageId) {
        _group = group;
        _currentMediaSender = sender == null
            ? ''
            : getContactDisplayName(sender);
      }
      return;
    }
    final group = widget.group;
    final message = currentMessage;
    if (message == null || group == null || group.isDirectChat) return;
    final sender = await rust_contacts.getContact(
      id: message.senderId!,
      transaction: currentDatabaseSession(),
    );
    // The media shows while this loads, so the user may have moved on.
    if (mounted &&
        sender != null &&
        currentMessage?.messageId == message.messageId) {
      _currentMediaSender =
          '${getContactDisplayName(sender)} (${group.groupName})';
    }
  }

  Future<void> _notifyMessageOpened(MediaFileService mediaLocal) async {
    // Keep the receipt tied to this item even if the viewer advances while
    // notification cleanup or the network request is still in progress.
    final message = currentMessage;
    if (message == null || _isOwnStory) return;
    // A story item is reported the first time only; replays are not news.
    if (_isStory && message.openedAt != null) return;
    var markAsOpenMessageIDs = [message.messageId];

    if (!_isStory &&
        userService.currentUser.automaticallyMarkEqualMediaFilesAsOpened &&
        mediaLocal.mediaFile.storedFileHash != null) {
      final messageIds = await rust_mediafiles.mediaMessageIdsByHash(
        hash: mediaLocal.mediaFile.storedFileHash!,
        sender: message.senderId!,
        transaction: currentDatabaseSession(),
      );

      if (!messageIds.contains(message.messageId)) {
        Log.error(
          'Original message ID was not returned from `getMessageIdsByMediaHash`.',
        );
        messageIds.add(message.messageId);
      }

      markAsOpenMessageIDs = messageIds;
    }

    await NativeNotificationService.cancelNotifications(markAsOpenMessageIDs);
    try {
      await RustApi.notifyMessagesOpened(
        contactId: message.senderId!,
        messageIds: markAsOpenMessageIDs,
      );
    } finally {
      await NativeNotificationService.cancelNotifications(markAsOpenMessageIDs);
    }
  }

  Future<void> _setupVideoPlayer(MediaFileService mediaLocal) async {
    final generation = _mediaLoadGeneration;
    bool isCurrent() => mounted && generation == _mediaLoadGeneration;
    final controller = VideoPlayerController.file(
      mediaLocal.tempPath,
      videoPlayerOptions: VideoPlayerOptions(),
    );

    try {
      await controller.initialize();
      if (!isCurrent() || videoController != null) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(
        _isStory || mediaLocal.mediaFile.displayLimitInMilliseconds == null,
      );
      if (!isCurrent()) {
        await controller.dispose();
        return;
      }
      void listener() {
        if (!isCurrent() || !identical(videoController, controller)) return;
        final duration = controller.value.duration.inSeconds;
        if (duration > 0) {
          progress.value = 1 - controller.value.position.inSeconds / duration;
        }
        if (!_isStory &&
            mediaLocal.mediaFile.displayLimitInMilliseconds != null &&
            controller.value.position == controller.value.duration) {
          unawaitedRustCall(advanceToNextMediaOrExit(), 'Advance video');
        }
      }

      _videoListener = listener;
      videoController = controller;
      controller.addListener(listener);
      await controller.play();
    } catch (error, stackTrace) {
      if (identical(videoController, controller)) {
        _disposeVideoController();
      } else {
        unawaitedRustCall(controller.dispose(), 'Dispose failed video');
      }
      if (!isCurrent()) return;
      setState(() => _videoPlaybackFailed = true);
      if (error is PlatformException && error.code == 'VideoError') {
        Log.warn('Could not open video', error, stackTrace);
      } else {
        Log.error(
          'Video player initialization failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  void _setupImageTimer(MediaFileService mediaLocal) {
    // A story image stays until the viewer moves on.
    if (!_isStory && mediaLocal.mediaFile.displayLimitInMilliseconds != null) {
      canBeSeenUntil = clock.now().add(
        Duration(
          milliseconds: mediaLocal.mediaFile.displayLimitInMilliseconds!,
        ),
      );
      if (mounted) {
        startProgressTimer();
      }
    }
  }

  void startProgressTimer() {
    nextMediaTimer?.cancel();
    progressTimer?.cancel();
    if (canBeSeenUntil != null) {
      nextMediaTimer = Timer(canBeSeenUntil!.difference(clock.now()), () {
        if (context.mounted) {
          advanceToNextMediaOrExit();
        }
      });
      progressTimer = Timer.periodic(const Duration(milliseconds: 16), (timer) {
        final mediaFile = currentMedia?.mediaFile;
        if (mediaFile == null) return;
        if (mediaFile.displayLimitInMilliseconds == null ||
            canBeSeenUntil == null) {
          return;
        }
        final difference = canBeSeenUntil!.difference(clock.now());
        // Calculate the progress as a value between 0.0 and 1.0
        progress.value =
            difference.inMilliseconds / (mediaFile.displayLimitInMilliseconds!);
      });
    }
  }

  Future<void> onPressedSaveToGallery() async {
    if (!mounted) return;
    final media = currentMedia;
    final msg = currentMessage;
    if (media == null) return;
    if (msg == null && !_isOwnStory) return;

    setState(() {
      imageSaving = true;
    });
    await media.storeMediaFile();
    // The user's own story item only goes to their memories: there is no
    // sender to tell that it was kept.
    if (msg == null || _isOwnStory) {
      if (!mounted) return;
      setState(() {
        imageSaved = true;
        imageSaving = false;
      });
      return;
    }
    await rust_messages.updateMessages(
      id: msg.messageId,
      byMedia: false,
      patch: const MessagePatch(mediaStored: true),
      transaction: currentDatabaseSession(),
    );
    await RustApi.sendEncryptedContentToGroup(
      groupId: msg.groupId,
      content: pb.EncryptedContent(
        mediaUpdate: pb.EncryptedContent_MediaUpdate(
          type: pb.EncryptedContent_MediaUpdate_Type.STORED,
          targetMessageId: msg.messageId,
        ),
      ).writeToBuffer(),
      onlySendIfNoReceiptsAreOpen: false,
    );
    if (!mounted) return;
    setState(() {
      imageSaved = true;
      imageSaving = false;
    });
  }

  void displayShortReactions() {
    final renderBox =
        mediaWidgetKey.currentContext!.findRenderObject() as RenderBox?;
    setState(() {
      showShortReactions = true;
      if (renderBox != null) {
        mediaViewerDistanceFromBottom = renderBox.size.height;
      }
    });
  }

  Widget bottomNavigation() {
    if (_isOwnStory) {
      return OwnStoryBottomBar(
        key: mediaWidgetKey,
        mediaFile: currentMedia?.mediaFile,
        onDeleted: advanceToNextMediaOrExit,
        saving: imageSaving,
        saved: imageSaved,
        onSave: currentMedia == null ? null : onPressedSaveToGallery,
      );
    }
    return MediaViewerBottomNavigationBar(
      key: mediaWidgetKey,
      currentMedia: currentMedia,
      currentMessage: currentMessage,
      imageSaving: imageSaving,
      imageSaved: imageSaved,
      showShortReactions: showShortReactions,
      onSaveToGallery: onPressedSaveToGallery,
      onToggleReactions: () {
        if (!showShortReactions) {
          displayShortReactions();
        } else {
          setState(() {
            showShortReactions = false;
          });
        }
      },
      onMessagePressed: () {
        displayShortReactions();
        setState(() {
          showSendTextMessageInput = true;
        });
      },
      onCameraPressed: () async {
        nextMediaTimer?.cancel();
        progressTimer?.cancel();
        await videoController?.pause();
        if (!mounted) return;
        final group = _group;
        if (group == null) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) {
              return CameraSendToView(group);
            },
          ),
        );
        if (mounted &&
            !_isStory &&
            currentMedia!.mediaFile.displayLimitInMilliseconds != null) {
          await advanceToNextMediaOrExit();
        } else {
          await videoController?.play();
        }
      },
    );
  }

  /// Shown only while the media downloads. A tap on it closes the viewer
  /// rather than waiting for the download.
  Widget _downloadLoader() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _close,
      child: Center(
        child: SizedBox(
          height: 60,
          width: 60,
          child: ThreeRotatingDots(
            size: 40,
            color: context.color.primary,
          ),
        ),
      ),
    );
  }

  void _close() {
    if (mounted) Navigator.pop(context);
  }

  void _sendTextMessage() {
    if (textMessageController.text.isNotEmpty) {
      unawaitedRustCall(
        RustApi.insertAndSendText(
          groupId: currentMessage!.groupId,
          text: textMessageController.messageText,
          quoteMessageId: currentMessage!.messageId,
        ),
        'insertAndSendText',
      );
      textMessageController.clear();
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      showSendTextMessageInput = false;
      showShortReactions = false;
      _lastTimeInputClosed = clock.now();
    });
  }

  void onScreenTapped() {
    if (_lastTimeInputClosed != null &&
        clock.now().difference(_lastTimeInputClosed!) <
            const Duration(milliseconds: 300)) {
      return;
    }
    if (showSendTextMessageInput) {
      setState(() {
        showShortReactions = false;
        showSendTextMessageInput = false;
        _lastTimeInputClosed = clock.now();
      });
      return;
    }
    advanceToNextMediaOrExit();
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardDismissObserver(
      showSendTextMessageInput: showSendTextMessageInput,
      onKeyboardDismissed: () {
        setState(() {
          showSendTextMessageInput = false;
          showShortReactions = false;
          _lastTimeInputClosed = clock.now();
        });
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        // Painted by the drag below, which fades it to show the chat.
        backgroundColor: Colors.transparent,
        body: DragToDismissComp(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          // Panning a zoomed image and typing a reply need the drags.
          enabled: !_mediaZoomed && !showSendTextMessageInput,
          onDismissed: _close,
          child: SafeArea(
            maintainBottomViewPadding: true,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_showDownloadingLoader) _downloadLoader(),
                if ((currentMedia != null || videoController != null) &&
                    (canBeSeenUntil == null || progress.value >= 0))
                  GestureDetector(
                    onTap: onScreenTapped,
                    onDoubleTap: (videoController == null)
                        ? null
                        : onScreenTapped,
                    child: MediaViewSizingHelper(
                      bottomNavigation: bottomNavigation(),
                      requiredHeight: 55,
                      child: MediaContentRenderer(
                        currentMedia: currentMedia,
                        videoController: videoController,
                        videoFailed: _videoPlaybackFailed,
                        onZoomChanged: (zoomed) {
                          if (zoomed != _mediaZoomed) {
                            setState(() => _mediaZoomed = zoomed);
                          }
                        },
                        photoLocation: PhotoLocationOverlay.decode(
                          currentMessage?.additionalMessageData,
                          fromMap: widget.story?.messages != null,
                        ),
                      ),
                    ),
                  ),
                if (displayTwonlyPresent)
                  TwonlyPresentOverlay(
                    onTap: () => loadAndDownloadCurrentMedia(showTwonly: true),
                  ),
                if (!_isOwnStory &&
                    currentMedia != null &&
                    currentMedia?.mediaFile.downloadState !=
                        DownloadState.ready)
                  Positioned.fill(child: _downloadLoader()),
                // A story with several items shows them as segments along the
                // top, a video filling its own as it plays.
                if (_isStory && _storyItemCount > 1 && currentMessage != null)
                  Positioned(
                    top: 4,
                    left: 10,
                    right: 10,
                    child: StoryProgressBar(
                      count: _storyItemCount,
                      current: _storyItemIndex.clamp(0, _storyItemCount - 1),
                      remaining: videoController == null ? null : progress,
                    ),
                  ),
                // A story image has no clock to show; a lone story video still
                // shows how far it has played.
                if ((canBeSeenUntil != null || progress.value >= 0) &&
                    !(_isStory &&
                        (videoController == null || _storyItemCount > 1)))
                  Positioned(
                    right: 20,
                    top: 27,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: ValueListenableBuilder<double>(
                            valueListenable: progress,
                            builder: (context, value, child) {
                              return CircularProgressIndicator(
                                value: value,
                                strokeWidth: 2,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                Positioned(
                  top: _isStory && _storyItemCount > 1 ? 14 : 10,
                  left: showSendTextMessageInput ? 0 : null,
                  right: showSendTextMessageInput ? 0 : 15,
                  child: Text(
                    _currentMediaSender,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: showSendTextMessageInput ? 24 : 14,
                      fontWeight: FontWeight.bold,
                      color: showSendTextMessageInput
                          ? null
                          : context.appColor(AppColor.mediaForegroundMuted),
                      shadows: [
                        Shadow(
                          color: context.appColor(AppColor.mediaScrim),
                          blurRadius: 5,
                        ),
                      ],
                    ),
                  ),
                ),
                if (showSendTextMessageInput)
                  MediaViewerMessageInput(
                    controller: textMessageController,
                    group: _group,
                    focusNode: _textMessageFocus,
                    safeAreaBottomPadding: MediaQuery.viewPaddingOf(
                      context,
                    ).bottom,
                    onHeight: (height) {
                      if (mounted) setState(() => _replyInputHeight = height);
                    },
                    onSubmitted: (value) => _sendTextMessage(),
                    onSendPressed: _sendTextMessage,
                  ),
                if (currentMessage != null)
                  AdditionalMessageContent(currentMessage!),
                if (currentMedia != null && !_isOwnStory)
                  ReactionButtons(
                    show: showShortReactions,
                    textInputFocused: showSendTextMessageInput,
                    textInputTop:
                        MediaViewerMessageInput.bottomOffsetOf(
                          context,
                          MediaQuery.viewPaddingOf(context).bottom,
                        ) +
                        _replyInputHeight,
                    mediaViewerDistanceFromBottom:
                        mediaViewerDistanceFromBottom,
                    groupId: currentMessage!.groupId,
                    messageId: currentMessage!.messageId,
                    emojiKey: emojiKey,
                    hide: () {
                      setState(() {
                        showShortReactions = false;
                        showSendTextMessageInput = false;
                        _lastTimeInputClosed = clock.now();
                      });
                    },
                  ),
                Positioned.fill(
                  child: EmojiFloatWidget(key: emojiKey),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

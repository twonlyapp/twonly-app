import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:fixnum/fixnum.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/database/stickers.dart' as rust_stickers;
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/keyvalue.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/location_metadata.service.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/keyvalue.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/media_view_sizing.helper.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/camera/share_image_contact_selection.view.dart';
import 'package:twonly/src/visual/views/camera/share_image_contact_selection_components/story_target_selector.comp.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/discard_media_dialog.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/display_time_picker.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_bottom_bar.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_canvas.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_image_tools.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_layer_stack.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_media_writer.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_side_toolbar.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_top_toolbar.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/image_item.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layer_data.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/video_trimmer.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/widget_share_explainer.dart';
import 'package:video_player/video_player.dart';

/// Lets the user edit a just taken (or shared) photo/video/gif and send it.
///
/// The screen is built out of four parts:
/// * [EditorCanvas] shows the media with all edits stacked on top of it
/// * [EditorTopToolbar] holds close/undo/redo
/// * [EditorSideToolbar] holds the editing tools
/// * [EditorBottomBar] holds save to gallery and send
///
/// The edits themselves live in an [EditorLayerStack], writing them to disk is
/// done by an [EditorMediaWriter].
class ShareImageEditorView extends StatefulWidget {
  const ShareImageEditorView({
    required this.sharedFromGallery,
    required this.mediaFileService,
    this.screenshotImage,
    this.hqImage,
    this.dualCameraInset,
    this.previewLink,
    super.key,
    this.sendToGroup,
    this.mainCameraController,
    this.flashbackLabel,
    this.bottomBarHeight,
  });
  final ScreenshotImageHelper? screenshotImage;

  /// HQ images: the camera's own photo, while it is being prepared. It
  /// replaces [screenshotImage] as soon as it is ready; null when there is
  /// none or it did not match the screenshot.
  final Future<ScreenshotImageHelper?>? hqImage;

  /// The dual camera's second picture, decoded. Placed on the photo as an
  /// inset the user can move, resize, delete or swap with the photo.
  final ScreenshotImageHelper? dualCameraInset;
  final Group? sendToGroup;
  final bool sharedFromGallery;
  final MediaFileService mediaFileService;
  final MainCameraController? mainCameraController;
  final PreviewLink? previewLink;

  /// "One year ago", ... when a flashback memory is shared; offered as the
  /// first filter and selected right away.
  final String? flashbackLabel;

  /// The space kept free below the media for the save and send buttons. The
  /// camera it was taken with passes what lies below its own preview, so the
  /// picture keeps its size when the editor opens over it.
  final double? bottomBarHeight;

  @override
  State<ShareImageEditorView> createState() => _ShareImageEditorView();
}

/// Long edge of an edited picture exported at the HQ photo's resolution. The
/// export is rendered as one texture, which every supported GPU allows at
/// this size.
const double _maxHqExportEdge = 4096;

/// How long sending waits for an HQ photo that is not ready yet, before the
/// picture goes out with the screenshot.
const Duration _hqImageWait = Duration(seconds: 2);

class _ShareImageEditorView extends State<ShareImageEditorView> {
  final layerStack = EditorLayerStack();
  late final EditorMediaWriter mediaWriter;

  double tabDownPosition = 0;
  bool sendingOrLoadingImage = true;
  bool loadingImage = true;
  bool _imageLoadFailed = false;
  bool isDisposed = false;
  HashSet<String> selectedGroupIds = HashSet();
  final StoryTarget storyTarget = StoryTarget();
  double pixelRatio = 1;
  VideoPlayerController? videoController;

  /// The cut the trimmer is showing. Held here as well as in the media row so
  /// dragging a handle repaints immediately instead of waiting on a write, and
  /// so the send path and the preview always agree on the same bounds.
  Duration _trimStart = Duration.zero;

  /// Null until the trimmer is dragged or a stored cut is loaded; it then means
  /// "the clip ends here" while null keeps the recording's own end.
  Duration? _trimEnd;

  /// The cutter stays hidden until the user opens it with the toolbar icon.
  bool _trimmerVisible = false;
  ImageItem currentImage = ImageItem();
  ScreenshotController screenshotController = ScreenshotController();
  Timer? _closeCameraTimer;
  late final StreamSubscription<List<Group>> _widgetGroupsSubscription;
  final GlobalKey _editorStackKey = GlobalKey();
  final GlobalKey _widgetActionKey = GlobalKey();
  Offset? _widgetActionCenter;
  bool _widgetActionMeasurementScheduled = false;

  bool _widgetRecipientAvailable = false;
  bool _sendToWidget = false;
  bool _updatingWidgetMode = false;
  bool _widgetExplainerPreferenceLoaded = false;
  bool _widgetExplainerDismissed =
      userService.currentUser.hideWidgetShareExplainer;
  bool _previousMediaSettingsCaptured = false;
  int? _displayLimitBeforeWidget;
  bool _requiresAuthBeforeWidget = false;
  bool _selectingSticker = false;
  bool _creatingSticker = false;
  FilterLocation? _sharedLocation;
  bool _loadingLocation = false;

  bool _dualCameraInsetAdded = false;

  /// Completes once the HQ photo replaced the screenshot, or will not.
  Future<void>? _hqImageApplied;
  bool _showsHqImage = false;
  bool _waitingForHqImage = false;

  /// Set once something was exported. A photo arriving after that would
  /// overwrite the export with the unedited photo, so it is dropped.
  bool _hqImageClosed = false;

  bool get _showWidgetExplainer =>
      _widgetRecipientAvailable &&
      _widgetExplainerPreferenceLoaded &&
      !_widgetExplainerDismissed;

  MediaFileService get mediaService => widget.mediaFileService;
  MediaFile get media => widget.mediaFileService.mediaFile;

  @override
  void initState() {
    super.initState();

    mediaWriter = EditorMediaWriter(
      mediaService: mediaService,
      layerStack: layerStack,
      screenshotController: screenshotController,
      gifSource: widget.screenshotImage,
      requestRebuild: () {
        if (mounted) setState(() {});
      },
    );

    if (media.type != MediaType.gif) {
      layerStack.addFilterLayer(flashbackLabel: widget.flashbackLabel);
    }

    final previewLink = widget.previewLink;
    if (previewLink != null && previewLink.shouldGeneratePreview) {
      layerStack.addLinkPreviewLayer(previewLink.url);
    }

    if (widget.sendToGroup != null) {
      selectedGroupIds.add(widget.sendToGroup!.groupId);
    }

    _widgetGroupsSubscription = watchRustDatabase(
      (control) => rust_groups.watchGroups(
        input: const db_groups.GroupQuery(
          filter: db_groups.GroupFilter.widgetShare,
        ),
        control: control,
      ),
    ).listen(_updateWidgetRecipientAvailability);
    unawaited(_loadWidgetExplainerPreference());
    if (media.type == MediaType.image || media.type == MediaType.gif) {
      _loadInitialImage();
    }

    if (media.type == MediaType.video) {
      _initVideoController();
    }
  }

  @override
  void dispose() {
    isDisposed = true;
    layerStack.clear();
    videoController?.dispose();
    unawaitedRustCall(
      rust_mediafiles.updateMediaFiles(
        id: media.mediaId,
        patch: const MediaFilePatch(isDraftMedia: false),
        transaction: currentDatabaseSession(),
      ),
      'Clear the draft state',
    );
    _closeCameraTimer?.cancel();
    unawaited(_widgetGroupsSubscription.cancel());
    super.dispose();
  }

  Future<void> _loadWidgetExplainerPreference() async {
    final preference = await KeyValueStore.get(
      KeyValueKeys.shareImageWidgetExplainer,
    );
    if (!mounted) return;
    setState(() {
      _widgetExplainerDismissed =
          _widgetExplainerDismissed || preference?['dismissed'] == true;
      _widgetExplainerPreferenceLoaded = true;
    });
  }

  Future<void> _dismissWidgetExplainer() async {
    setState(() => _widgetExplainerDismissed = true);
    await Future.wait([
      KeyValueStore.put(
        KeyValueKeys.shareImageWidgetExplainer,
        const {'dismissed': true},
      ),
      UserService.update((u) => u.hideWidgetShareExplainer = true),
    ]);
  }

  void _updateWidgetRecipientAvailability(List<Group> widgetGroups) {
    final fixedGroupId = widget.sendToGroup?.groupId;
    final recipientAvailable =
        media.type == MediaType.image &&
        (fixedGroupId == null
            ? widgetGroups.isNotEmpty
            : widgetGroups.any((group) => group.groupId == fixedGroupId));

    if (mounted && recipientAvailable != _widgetRecipientAvailable) {
      setState(() => _widgetRecipientAvailable = recipientAvailable);
    }
    if (!recipientAvailable && _sendToWidget && !_updatingWidgetMode) {
      unawaited(_setSendToWidget(false));
    }
  }

  void _scheduleWidgetActionMeasurement() {
    if (_widgetActionMeasurementScheduled) return;
    _widgetActionMeasurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _widgetActionMeasurementScheduled = false;
      if (!mounted || !_showWidgetExplainer) return;

      final actionBox =
          _widgetActionKey.currentContext?.findRenderObject() as RenderBox?;
      final stackBox =
          _editorStackKey.currentContext?.findRenderObject() as RenderBox?;
      if (actionBox == null || stackBox == null || !actionBox.hasSize) return;

      final topLeft = actionBox.localToGlobal(
        Offset.zero,
        ancestor: stackBox,
      );
      final center = topLeft + actionBox.size.center(Offset.zero);
      if (_widgetActionCenter != center) {
        setState(() => _widgetActionCenter = center);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // loading the media
  // ---------------------------------------------------------------------------

  void _loadInitialImage() {
    final retrying = _imageLoadFailed;
    setState(() {
      _imageLoadFailed = false;
      loadingImage = true;
      sendingOrLoadingImage = true;
    });
    final source = widget.screenshotImage;
    if (source != null) {
      // Re-read file-backed images on retry instead of retaining damaged bytes.
      unawaited(
        loadImage(
          retrying && source.file != null && source.image == null
              ? ScreenshotImageHelper(file: source.file)
              : source,
        ),
      );
      return;
    }
    if (mediaService.tempPath.existsSync()) {
      unawaited(loadImage(ScreenshotImageHelper(file: mediaService.tempPath)));
    } else {
      unawaited(
        loadImage(ScreenshotImageHelper(file: mediaService.originalPath)),
      );
    }
  }

  void _initVideoController() {
    setState(() {
      sendingOrLoadingImage = false;
      loadingImage = false;
    });
    final controller = VideoPlayerController.file(
      mediaService.originalPath,
      videoPlayerOptions: VideoPlayerOptions(),
    );
    videoController = controller;
    unawaited(_startVideo(controller));
  }

  Future<void> _startVideo(VideoPlayerController controller) async {
    try {
      await controller.setLooping(true);
      await controller.initialize();
      if (!mounted) return;
      _loadStoredTrim();
      if (_trimStart > Duration.zero) await controller.seekTo(_trimStart);
      await controller.play();
      if (mounted) setState(() {});
    } on Object catch (error, stackTrace) {
      if (error is! PlatformException || error.code != 'VideoError') {
        Log.error(
          'Could not start the editor video',
          error: error,
          stackTrace: stackTrace,
        );
        return;
      }
      // A recording stopped right after it started can hold no frame, which no
      // player opens. The recipient could not watch it either.
      Log.warn('Could not open the editor video', error, stackTrace);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      showSnackbar(context, context.lang.videoLoadFailed);
      Navigator.pop(context, false);
    }
  }

  /// Restores a cut made before the editor was closed and reopened on the same
  /// draft. Bounds that no longer fit the recording are dropped rather than
  /// clamped, because a mismatch means they belong to a different clip.
  void _loadStoredTrim() {
    final duration = videoController?.value.duration ?? Duration.zero;
    final start = mediaService.trimStart;
    final end = mediaService.trimEnd;
    if (start != null && start > Duration.zero && start < duration) {
      _trimStart = start;
    }
    if (end != null && end > _trimStart && end < duration) {
      _trimEnd = end;
    }
  }

  /// Where the clip ends, with "not cut" resolved to the end of the recording.
  Duration get _effectiveTrimEnd =>
      _trimEnd ?? videoController?.value.duration ?? Duration.zero;

  /// Stores the cut once the finger lifts. An end on the last frame is stored
  /// as "not cut" so a clip nobody shortened never carries a bound that a
  /// re-encode could round past its own duration.
  Future<void> _persistTrim(Duration start, Duration end) async {
    final duration = videoController?.value.duration ?? Duration.zero;
    await mediaService.setTrim(
      start > Duration.zero ? start : null,
      end < duration ? end : null,
    );
  }

  Future<void> loadImage(ScreenshotImageHelper screenshotImage) async {
    final started = Stopwatch()..start();
    final source = screenshotImage.image != null
        ? 'decoded'
        : screenshotImage.imageBytes != null
        ? 'bytes'
        : screenshotImage.imageBytesFuture != null
        ? 'future'
        : screenshotImage.file != null
        ? 'file'
        : 'none';
    var stage = 'read_source';
    int? byteCount;
    try {
      if (screenshotImage.image == null) {
        final imageBytes = await screenshotImage.getBytes();
        byteCount = imageBytes?.length;
        if (!mounted) return;
        if (imageBytes == null || imageBytes.isEmpty) {
          throw const FormatException('Image data is missing or empty');
        }
        Log.info(
          'Decoding editor ${media.type.name}: ${imageBytes.length} bytes',
        );
        stage = 'decode';
        final image = await decodeImageFromList(imageBytes);
        if (!mounted) {
          image.dispose();
          return;
        }
        screenshotImage.image = image;
      }
      if (!mounted) return;
      // Runs in the background: encoding a camera photo takes long enough to
      // noticeably delay the send button.
      mediaWriter.storeAsDraft(screenshotImage);
      currentImage.load(screenshotImage);

      // Stopped, not closed: going back to the camera only has to start it.
      _closeCameraTimer = Timer(const Duration(milliseconds: 500), () async {
        if (mounted) {
          await widget.mainCameraController?.suspendCamera();
        }
      });

      setState(() {
        layerStack.insertBackgroundLayer(currentImage);
        _addDualCameraInset();
      });
      final hqImage = widget.hqImage;
      if (hqImage != null) _hqImageApplied ??= _applyHqImage(hqImage);
      await _waitUntilBackgroundIsPainted();
    } on Object catch (error, stackTrace) {
      Log.error(
        'Could not load editor image',
        error: error,
        stackTrace: stackTrace,
        diagnostics: {
          'stage': stage,
          'source': source,
          'byte_count': byteCount,
          'media_type': media.type.name,
          'shared_from_gallery': widget.sharedFromGallery,
          'elapsed_ms': started.elapsedMilliseconds,
          'mounted': mounted,
        },
      );
      if (mounted) {
        setState(() {
          _imageLoadFailed = true;
          loadingImage = false;
        });
      }
    }
  }

  /// Adds the dual camera's second picture as an inset. Runs during
  /// [initState] for a decoded photo, so the layer places itself.
  void _addDualCameraInset() {
    final inset = widget.dualCameraInset;
    if (_dualCameraInsetAdded || inset?.image == null) return;
    _dualCameraInsetAdded = true;
    final layer = DualCameraInsetLayerData(
      key: GlobalKey(),
      picture: inset!,
      widthFactor: DualCameraPreviewView.insetWidthFactor,
    );
    layer.onTap = () => _swapDualCameraInset(layer);
    layerStack.add(layer);
  }

  /// Makes the inset the photo and the photo the inset.
  void _swapDualCameraInset(DualCameraInsetLayerData inset) {
    final photo = currentImage.image;
    if (photo?.image == null || _showsHqImage) return;
    currentImage.load(inset.picture);
    mediaWriter.storeAsDraft(inset.picture);
    inset.picture = photo!;
    setState(() {});
  }

  /// Puts the HQ photo in place of the screenshot. Both show the same
  /// picture at the same aspect ratio, so edits made meanwhile stay where they
  /// are.
  Future<void> _applyHqImage(Future<ScreenshotImageHelper?> pending) async {
    final hq = await pending;
    final image = hq?.image;
    if (hq == null || image == null) return;
    if (!mounted || _hqImageClosed) {
      image.dispose();
      return;
    }
    currentImage.load(hq);
    _showsHqImage = true;
    // A draft is restored after a restart, so it gets the photo as well.
    mediaWriter.storeAsDraft(hq);
    setState(() {});
  }

  /// Gives an HQ photo that is not ready yet a moment, so a quick send does
  /// not go out with the screenshot. Called before anything is exported.
  Future<void> _settleHqImage() async {
    final applying = _hqImageApplied;
    if (applying != null && !_hqImageClosed) {
      _waitingForHqImage = true;
      try {
        await applying.timeout(_hqImageWait, onTimeout: () {});
      } finally {
        _waitingForHqImage = false;
      }
    }
    _hqImageClosed = true;
  }

  /// With the HQ photo as background, an edited picture is exported at the
  /// photo's resolution instead of the screen's.
  double get _exportPixelRatio {
    final photo = currentImage.image?.image;
    final canvas = screenshotController.size;
    if (!_showsHqImage || photo == null || canvas == null || canvas.isEmpty) {
      return pixelRatio;
    }
    final photoRatio = math.max(
      photo.width / canvas.width,
      photo.height / canvas.height,
    );
    final textureLimit =
        _maxHqExportEdge / math.max(canvas.width, canvas.height);
    return math.max(pixelRatio, math.min(photoRatio, textureLimit));
  }

  /// Sending is possible once the photo is on screen. The export no longer
  /// depends on that frame: an edited image is drawn over the photo painted
  /// from memory (see [EditorMediaWriter.captureCanvasImage]) and an unedited
  /// one is the photo itself, so neither can come out transparent.
  Future<void> _waitUntilBackgroundIsPainted() async {
    await SchedulerBinding.instance.endOfFrame;
    if (!mounted) return;
    setState(() {
      sendingOrLoadingImage = false;
      loadingImage = false;
    });
  }

  // ---------------------------------------------------------------------------
  // toolbar actions
  // ---------------------------------------------------------------------------

  Future<void> _toggleAudio() async {
    await mediaService.toggleRemoveAudio();
    if (mediaService.removeAudio) {
      await videoController?.setVolume(0);
    } else {
      await videoController?.setVolume(100);
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleRequiresAuth() async {
    await mediaService.setRequiresAuth(!media.requiresAuthentication);
    // A twonly can go to several chats, but never into a story.
    storyTarget.clear();
    if (mounted) setState(() {});
  }

  Future<void> _setSendToWidget(bool enabled) async {
    if (_updatingWidgetMode || (enabled && !_widgetRecipientAvailable)) return;

    if (widget.sendToGroup == null) {
      selectedGroupIds.clear();
    }
    storyTarget.clear();

    if (enabled) {
      _displayLimitBeforeWidget = media.displayLimitInMilliseconds;
      _requiresAuthBeforeWidget = media.requiresAuthentication;
      _previousMediaSettingsCaptured = true;
    }

    setState(() {
      _sendToWidget = enabled;
      _updatingWidgetMode = true;
    });

    try {
      if (enabled) {
        if (media.displayLimitInMilliseconds != null) {
          await mediaService.setDisplayLimit(null);
        }
        if (media.requiresAuthentication) {
          await mediaService.setRequiresAuth(false);
        }
      } else if (_previousMediaSettingsCaptured) {
        if (media.displayLimitInMilliseconds != _displayLimitBeforeWidget) {
          await mediaService.setDisplayLimit(_displayLimitBeforeWidget);
        }
        if (media.requiresAuthentication != _requiresAuthBeforeWidget) {
          await mediaService.setRequiresAuth(_requiresAuthBeforeWidget);
        }
        _previousMediaSettingsCaptured = false;
      }
    } finally {
      if (mounted) {
        setState(() => _updatingWidgetMode = false);
        if (_sendToWidget && !_widgetRecipientAvailable) {
          unawaited(_setSendToWidget(false));
        }
      }
    }
  }

  Future<void> _editDisplayTime() async {
    await showDisplayTimePicker(
      context,
      mediaService: mediaService,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  Future<EditorColorSampler?> _loadEditorColorSampler() async {
    final screenshot = await mediaWriter.captureCanvasImage(pixelRatio);
    final image = screenshot?.image;
    if (image == null) return null;
    final sampler = await EditorImageColorSampler.fromImage(image);
    return sampler?.sample;
  }

  void _startStickerSelection() {
    if (_selectingSticker || _creatingSticker) return;
    setState(() => _selectingSticker = true);
  }

  void _cancelStickerSelection() {
    if (_creatingSticker) return;
    setState(() => _selectingSticker = false);
  }

  Future<void> _createStickerFromSelection(
    Rect selection,
    Size editorSize,
  ) async {
    if (_creatingSticker) return;
    setState(() => _creatingSticker = true);
    try {
      final screenshot = await mediaWriter.captureCanvasImage(pixelRatio);
      final image = screenshot?.image;
      final pixels = await screenshot?.pixels();
      if (image == null || pixels == null) {
        throw StateError('Could not capture the editor for a sticker.');
      }
      // Cut the selection from the raw pixels and encode only that part.
      final crop = editorRectToImageCrop(
        selection: selection,
        editorSize: editorSize,
        imageWidth: image.width,
        imageHeight: image.height,
      );
      final croppedBytes = await RustApi.encodeRgbaPng(
        rgba: cropRgba(
          pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
          imageWidth: image.width,
          crop: crop,
        ),
        width: crop.width,
        height: crop.height,
      );
      final sticker = await StickerService.createFromBytes(croppedBytes);
      if (!mounted) return;

      final stickerSize = selection.longestSide.clamp(80.0, 240.0);
      final aspect = sticker.width / sticker.height;
      final displayedWidth = aspect >= 1 ? stickerSize : stickerSize * aspect;
      final displayedHeight = aspect >= 1 ? stickerSize / aspect : stickerSize;
      layerStack.add(
        StickerLayerData(
          key: GlobalKey(),
          webp: sticker.webp,
          contentHash: sticker.contentHash,
          width: sticker.width,
          height: sticker.height,
          size: stickerSize,
          offset: centeredStickerLayerOffset(
            editorSize: editorSize,
            displayedStickerSize: Size(displayedWidth, displayedHeight),
          ),
        ),
      );
      unawaitedRustCall(
        rust_stickers.recordStickerUse(
          hash: sticker.contentHash,
          transaction: currentDatabaseSession(),
        ),
        'recordEditorStickerUse',
      );
      setState(() {
        _creatingSticker = false;
        _selectingSticker = false;
      });
    } on Object catch (error) {
      Log.warn('Could not create sticker from editor selection: $error');
      if (!mounted) return;
      setState(() => _creatingSticker = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.lang.stickerCreateFailed)),
      );
    }
  }

  Future<void> _onClosePressed() async {
    if (!layerStack.hasUserAddedLayers) {
      Navigator.pop(context, false);
      return;
    }
    await askToCloseThenClose();
  }

  Future<void> askToCloseThenClose() async {
    final shouldPop = await askToDiscardMedia(context);
    if (mounted && shouldPop) {
      Navigator.pop(context);
    }
  }

  // ---------------------------------------------------------------------------
  // sending
  // ---------------------------------------------------------------------------

  void updateSelectedGroupIds(String groupId, bool checked) {
    // ShareImageView rebuilds its own controls. Rebuilding this editor while it
    // is covered by that route needlessly redraws the full media composition.
    if (checked) {
      selectedGroupIds.add(groupId);
    } else {
      selectedGroupIds.remove(groupId);
    }
  }

  Future<ScreenshotImageHelper?> storeImageAsOriginal() async {
    await _settleHqImage();
    return mediaWriter.storeImageAsOriginal(_exportPixelRatio);
  }

  Future<void> _toggleLocation() async {
    if (_loadingLocation) return;
    if (_sharedLocation != null) {
      setState(() => _sharedLocation = null);
      return;
    }
    setState(() => _loadingLocation = true);
    FilterLocation? location;
    try {
      if (await LocationMetadataService.requestPrecisePermission()) {
        final filter = layerStack.all.whereType<FilterLayerData>().firstOrNull;
        location = filter?.location ?? await RustApi.sharePhotoLocation();
      }
    } on Object catch (error) {
      Log.warn('Could not include media location: $error');
    }
    if (!mounted) return;
    setState(() {
      _sharedLocation = location;
      _loadingLocation = false;
    });
    if (location == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.lang.locationFilterUnavailable)),
      );
    }
  }

  AdditionalMessageData? getAdditionalData() {
    final link = widget.previewLink?.url.toString();
    final location = _photoLocation();
    if (link == null && location == null) return null;
    return AdditionalMessageData(
      type: link != null
          ? AdditionalMessageData_Type.LINK
          : AdditionalMessageData_Type.PHOTO_LOCATION,
      link: link,
      photoLocation: location,
    );
  }

  /// Either the visible filter or the explicit pin action shares coordinates.
  /// A pin without the filter keeps the media free of an overlay.
  PhotoLocationData? _photoLocation() {
    final filter = layerStack.all.whereType<FilterLayerData>().firstOrNull;
    final showFilter = filter?.locationSelected ?? false;
    final location = showFilter
        ? filter?.location ?? _sharedLocation
        : _sharedLocation;
    if (location == null) return null;
    final rect = showFilter
        ? screenshotController.relativeRect(filter!.locationCardKey)
        : null;
    return PhotoLocationData(
      latitude: location.latitude,
      longitude: location.longitude,
      accuracy: location.accuracy,
      fixTimestampMs: Int64(location.fixTimestampMs),
      mapLeft: rect?.left,
      mapTop: rect?.top,
      mapWidth: rect?.width,
      mapHeight: rect?.height,
      mapLatitude: filter?.locationCamera?.target.latitude,
      mapLongitude: filter?.locationCamera?.target.longitude,
      mapZoom: filter?.locationCamera?.zoom,
      hideFilter: rect == null,
    );
  }

  Future<void> pushShareImageView() async {
    if (sendingOrLoadingImage || _loadingLocation || _imageLoadFailed) return;
    if (_waitingForHqImage) return;
    // Before the share view covers the editor, which the export captures.
    await _settleHqImage();
    if (isDisposed || !mounted) return;
    // Measure the visible filter before the writer hides it for capture.
    final metadata = getAdditionalData();
    final mediaStoreFuture = storeImageAsOriginal();

    await videoController?.pause();
    if (isDisposed || !mounted) return;
    final wasSend = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => ShareImageView(
          selectedGroupIds: selectedGroupIds,
          updateSelectedGroupIds: updateSelectedGroupIds,
          mediaStoreFuture: mediaStoreFuture,
          mediaFileService: mediaService,
          additionalData: metadata,
          sendToWidget: _sendToWidget,
          storyTarget: storyTarget,
        ),
      ),
    );
    if (wasSend != null && wasSend && mounted) {
      widget.mainCameraController?.onImageSend();
      Navigator.pop(context, true);
    } else {
      await videoController?.play();
    }
  }

  Future<void> sendImageToSinglePerson() async {
    if (sendingOrLoadingImage || _loadingLocation) return;
    setState(() {
      sendingOrLoadingImage = true;
    });
    await _settleHqImage();

    if (!context.mounted) return;

    widget.mainCameraController?.onImageSend();

    final metadata = getAdditionalData();
    try {
      // must be awaited so the widget for the screenshot is not already disposed when sending..
      await storeImageAsOriginal();

      // Insert media file into the messages database and start uploading process in the background
      await RustApi.sendMediaToGroups(
        mediaId: mediaService.mediaFile.mediaId,
        groupIds: [widget.sendToGroup!.groupId],
        additionalMessageData: metadata?.writeToBuffer(),
        widgetOnly: _sendToWidget,
      );
    } on Object catch (error, stackTrace) {
      // Leaving the app while the send starts closes the database under it.
      // Nothing was sent then, so the user gets the send button back.
      if (isBackgroundCancellation(error)) {
        Log.warn('Could not send media', error, stackTrace);
      } else {
        Log.error('Could not send media', error: error, stackTrace: stackTrace);
      }
      if (!mounted) return;
      setState(() => sendingOrLoadingImage = false);
      showSnackbar(context, context.lang.mediaSendFailed);
      return;
    }

    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  // ---------------------------------------------------------------------------
  // layout
  // ---------------------------------------------------------------------------

  /// The cutter only makes sense once the player knows how long the recording
  /// is, and only for a video that is still being edited.
  bool get _canTrim =>
      media.type == MediaType.video &&
      videoController != null &&
      videoController!.value.isInitialized &&
      videoController!.value.duration > Duration.zero;

  /// Tapping anywhere on the media adds a text layer at that position.
  void _onCanvasTap() {
    layerStack.addTextLayer(offset: Offset(0, tabDownPosition));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_imageLoadFailed) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MyIcon(MyIcons.brokenImageOutlined, size: 48),
                const SizedBox(height: 16),
                Text(context.lang.imageLoadFailed),
                TextButton(
                  onPressed: _loadInitialImage,
                  child: Text(context.lang.retry),
                ),
                TextButton(
                  onPressed: _onClosePressed,
                  child: Text(context.lang.close),
                ),
              ],
            ),
          ),
        ),
      );
    }
    pixelRatio = MediaQuery.of(context).devicePixelRatio;
    if (_showWidgetExplainer) _scheduleWidgetActionMeasurement();

    final double widgetExplainerWidth = math.min(
      340,
      MediaQuery.sizeOf(context).width - 82,
    );
    final widgetActionCenter = _widgetActionCenter;

    return PopScope<bool?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_creatingSticker) return;
        if (_selectingSticker) {
          _cancelStickerSelection();
          return;
        }
        await askToCloseThenClose();
      },
      child: Scaffold(
        backgroundColor: widget.sharedFromGallery ? null : Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: Stack(
          key: _editorStackKey,
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTapDown: (details) {
                if (details.globalPosition.dy > 60) {
                  tabDownPosition = details.globalPosition.dy - 60;
                } else {
                  tabDownPosition = details.globalPosition.dy;
                }
              },
              onTap: _selectingSticker ? null : _onCanvasTap,
              child: MediaViewSizingHelper.cameraEditor(
                bottomNavigationHeight: widget.bottomBarHeight ?? 59,
                bottomNavigation: IgnorePointer(
                  ignoring: _selectingSticker,
                  child: EditorBottomBar(
                    mediaService: mediaService,
                    sendToGroup: widget.sendToGroup,
                    isLoadingImage: loadingImage,
                    isSending:
                        sendingOrLoadingImage ||
                        _updatingWidgetMode ||
                        _loadingLocation,
                    storeImageAsOriginal: storeImageAsOriginal,
                    onAddMoreRecipients: pushShareImageView,
                    onSend: () async {
                      if (widget.sendToGroup == null) {
                        return pushShareImageView();
                      }
                      await sendImageToSinglePerson();
                    },
                  ),
                ),
                child: EditorCanvas(
                  layerStack: layerStack,
                  screenshotController: screenshotController,
                  image: currentImage,
                  pixelRatio: pixelRatio,
                  videoController: videoController,
                  onLayersUpdated: () => setState(() {}),
                  bottomOverlay: (_canTrim && _trimmerVisible)
                      ? VideoTrimmer(
                          controller: videoController!,
                          start: _trimStart,
                          end: _effectiveTrimEnd,
                          onChanged: (start, end) {
                            setState(() {
                              _trimStart = start;
                              _trimEnd = end;
                            });
                          },
                          onChangeEnd: _persistTrim,
                        )
                      : null,
                  stickerSelectionActive: _selectingSticker,
                  stickerSelectionBusy: _creatingSticker,
                  onCancelStickerSelection: _cancelStickerSelection,
                  onConfirmStickerSelection: _createStickerFromSelection,
                ),
              ),
            ),
            if (!_selectingSticker)
              Positioned(
                top: 10,
                left: 5,
                right: 0,
                child: SafeArea(
                  child: EditorTopToolbar(
                    layerStack: layerStack,
                    onClose: _onClosePressed,
                    onChanged: () => setState(() {}),
                  ),
                ),
              ),
            if (!_selectingSticker &&
                _showWidgetExplainer &&
                widgetActionCenter != null)
              Positioned(
                left: math.max(
                  12,
                  widgetActionCenter.dx + 24 - widgetExplainerWidth,
                ),
                top: widgetActionCenter.dy,
                width: widgetExplainerWidth,
                child: FractionalTranslation(
                  translation: const Offset(0, -0.5),
                  child: WidgetShareExplainer(
                    onDismiss: _dismissWidgetExplainer,
                  ),
                ),
              ),
            if (!_selectingSticker)
              Positioned(
                right: 6,
                top: 100,
                child: Container(
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: SafeArea(
                    child: EditorSideToolbar(
                      layerStack: layerStack,
                      mediaService: mediaService,
                      onChanged: () => setState(() {}),
                      onEditDisplayTime: _editDisplayTime,
                      onToggleAudio: _toggleAudio,
                      onToggleRequiresAuth: _toggleRequiresAuth,
                      includeLocation: _sharedLocation != null,
                      loadingLocation: _loadingLocation,
                      onToggleLocation: _toggleLocation,
                      sendToWidget: _sendToWidget,
                      showWidgetOption: _widgetRecipientAvailable,
                      highlightWidgetOption: _showWidgetExplainer,
                      isUpdatingWidgetMode: _updatingWidgetMode,
                      widgetActionKey: _widgetActionKey,
                      onToggleSendToWidget: () =>
                          _setSendToWidget(!_sendToWidget),
                      colorSamplerLoader: media.type == MediaType.image
                          ? _loadEditorColorSampler
                          : null,
                      onCreateStickerFromImage: _startStickerSelection,
                      canTrim: _canTrim,
                      trimmerVisible: _trimmerVisible,
                      onToggleTrimmer: () =>
                          setState(() => _trimmerVisible = !_trimmerVisible),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

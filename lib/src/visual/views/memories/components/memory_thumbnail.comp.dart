import 'dart:async';
import 'dart:io';

import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/memories/memories_cloud.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/selectable_thumbnail.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/memories/components/memory_transition_painter.dart';

class MemoriesThumbnailComp extends StatefulWidget {
  const MemoriesThumbnailComp({
    required this.galleryItem,
    required this.onTap,
    this.index = 0,
    this.onLongPress,
    this.selectionMode = false,
    this.isSelected = false,
    this.activeMediaIdNotifier,
    this.precacheOnPress = true,
    super.key,
  });

  final MemoryItem galleryItem;
  final int index;
  final GestureTapCallback onTap;
  final GestureLongPressCallback? onLongPress;
  final bool selectionMode;
  final bool isSelected;
  final ValueNotifier<String?>? activeMediaIdNotifier;

  /// Whether a press starts decoding the full image, for tiles that open it.
  final bool precacheOnPress;

  @override
  State<MemoriesThumbnailComp> createState() => _MemoriesThumbnailCompState();
}

class _MemoriesThumbnailCompState extends State<MemoriesThumbnailComp> {
  ImageProvider? _imageProvider;
  File? _selectedImageFile;
  ImageStream? _imageStream;
  ImageInfo? _imageInfo;
  int _retries = 0;
  bool _hasStoredFile = false;

  /// A tile asks for a missing thumbnail once. Retrying whenever the attempt
  /// finishes would spin forever for media whose thumbnail cannot be produced,
  /// and every one of those turns is a database round trip on the UI isolate.
  bool _recoveryRequested = false;
  late final ImageStreamListener _listener;

  @override
  void initState() {
    super.initState();

    _listener = ImageStreamListener(
      (info, _) {
        if (mounted) {
          setState(() {
            _imageInfo = info;
          });
        }
      },
      onError: (exception, stackTrace) {
        if (mounted) {
          setState(() {
            _imageProvider = null;
            _imageInfo = null;
            _selectedImageFile = null;
          });
        }
      },
    );
    _resolveImage();
  }

  /// Whether a file is there and has content, in a single stat call. This runs
  /// synchronously for every tile the grid builds, so the probe stays cheap.
  static bool _isReadable(File file) {
    final stat = file.statSync();
    return stat.type != FileSystemEntityType.notFound && stat.size > 0;
  }

  void _resolveImage() {
    if (_retries > 3) return;
    final media = widget.galleryItem.mediaService;
    final hasThumbnail = _isReadable(media.thumbnailPath);
    final hasStored = _isReadable(media.storedPath);
    _hasStoredFile = hasStored;
    final isImageOrGif =
        media.mediaFile.type == MediaType.image ||
        media.mediaFile.type == MediaType.gif;

    _selectedImageFile = null;

    if (hasThumbnail) {
      _imageProvider = FileImage(media.thumbnailPath);
      _selectedImageFile = media.thumbnailPath;
    } else if (hasStored && isImageOrGif) {
      _imageProvider = FileImage(media.storedPath);
      _selectedImageFile = media.storedPath;
    }

    if (!hasThumbnail && !_recoveryRequested) {
      _recoveryRequested = true;
      // Either source may come back without having written anything, so the
      // result is judged by the file itself and the tile falls back to the
      // blurhash rather than asking again.
      final recovery = hasStored
          ? media.createThumbnail()
          : MemoriesCloudService.downloadFromCloud(media, isThumbnail: true);
      unawaited(
        recovery.then((_) {
          if (mounted && _isReadable(media.thumbnailPath)) {
            _resolveImage();
          }
        }),
      );
    }

    if (_imageProvider != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final provider = _imageProvider;
        if (provider == null) return;
        final stream = provider.resolve(createLocalImageConfiguration(context));
        // Swapping only on a different key keeps the listener count at one:
        // dropping the old stream before the new one is resolved would leave
        // the listener attached to a completer nothing removes it from, and a
        // completer with listeners keeps its decoded image alive.
        if (stream.key == _imageStream?.key) return;
        _imageStream?.removeListener(_listener);
        _imageStream = stream;
        stream.addListener(_listener);
      });
      // A post-frame callback only runs once a frame is coming, and a preview
      // that arrived late resolves while the app is sitting idle.
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void didUpdateWidget(covariant MemoriesThumbnailComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldMedia = oldWidget.galleryItem.mediaService.mediaFile;
    final media = widget.galleryItem.mediaService.mediaFile;
    final changedMedia = oldMedia.mediaId != media.mediaId;
    final sourceBecameAvailable =
        !oldMedia.stored && media.stored ||
        !oldMedia.hasThumbnail && media.hasThumbnail;
    if (changedMedia || sourceBecameAvailable) {
      _imageStream?.removeListener(_listener);
      _imageStream = null;
      _imageProvider = null;
      _imageInfo = null;
      _retries = 0;
      _recoveryRequested = false;
      _selectedImageFile = null;
      _resolveImage();
    }
  }

  @override
  void dispose() {
    _imageStream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.galleryItem.mediaService;
    final isVideo = media.mediaFile.type == MediaType.video;
    final cachedInfo = _imageInfo;
    final mediaId = media.mediaFile.mediaId;

    Widget buildHero(String tag) {
      return Hero(
        key: ValueKey(tag),
        tag: tag,
        transitionOnUserGestures: true,
        flightShuttleBuilder: cachedInfo != null
            ? (
                flightContext,
                animation,
                flightDirection,
                fromHeroContext,
                toHeroContext,
              ) {
                final type = media.mediaFile.type;
                return MemoryHeroShuttle(
                  thumbnail: cachedInfo,
                  file: type == MediaType.image || type == MediaType.gif
                      ? viewerSourceFile(media)
                      : null,
                  animation: animation,
                  thumbnailFit: BoxFit.cover,
                  viewerFit: BoxFit.contain,
                );
              }
            : null,
        child: SelectableThumbnailComp(
          isSelected: widget.isSelected,
          selectionMode: widget.selectionMode,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cachedInfo != null)
                RawImage(
                  image: cachedInfo.image,
                  fit: BoxFit.cover,
                )
              else if (_imageProvider != null)
                Image(
                  image: _imageProvider!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (context, error, stackTrace) {
                    if (error.toString().contains('Invalid image data')) {
                      final fileToDelete = _selectedImageFile;
                      _selectedImageFile = null;
                      if (fileToDelete != null) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          try {
                            if (fileToDelete.existsSync()) {
                              fileToDelete.deleteSync();
                            }
                          } catch (_) {}
                          if (_retries < 3) {
                            _retries++;
                            // The broken file is gone, so fetching it again is
                            // a new attempt rather than the one already made.
                            _recoveryRequested = false;
                            _resolveImage();
                          }
                        });
                      }
                    }
                    Log.warn(error);
                    return ColoredBox(
                      color: context.color.surfaceContainerHigh,
                      child: Center(
                        child: MyIcon(
                          MyIcons.imageOutlined,
                          color: context.color.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                )
              else if (media.mediaFile.blurhash != null)
                BlurHash(
                  hash: media.mediaFile.blurhash!,
                  optimizationMode: BlurHashOptimizationMode.approximation,
                )
              else
                ColoredBox(
                  color: context.color.surfaceContainerHigh,
                  child: Center(
                    child: MyIcon(
                      MyIcons.imageOutlined,
                      color: context.color.onSurfaceVariant,
                    ),
                  ),
                ),
              if (isVideo)
                Positioned.fill(
                  child: Center(
                    child: MyIcon(
                      MyIcons.playCircleOutline,
                      color: context.appColor(AppColor.mediaForeground),
                      size: 32,
                      shadows: [
                        Shadow(
                          color: context.appColor(AppColor.mediaScrim),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
                ),
              if (media.mediaFile.isFavorite)
                Positioned(
                  bottom: 6,
                  left: 6,
                  child: MyIcon(
                    MyIcons.favorite,
                    color: context.color.error,
                    size: 16,
                    shadows: [
                      Shadow(
                        color: context.appColor(AppColor.mediaScrim),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                ),
              Builder(
                builder: (context) {
                  final hasStored = _hasStoredFile;
                  final MyIcons iconData;
                  final Color color;

                  switch (media.mediaFile.cloudState) {
                    case CloudState.none:
                      iconData = MyIcons.cloudOffOutlined;
                      color = context.appColor(AppColor.mediaForegroundMuted);
                    case CloudState.pending:
                      iconData = MyIcons.cloudUploadOutlined;
                      color = context.appColor(AppColor.mediaForegroundMuted);
                    case CloudState.uploaded:
                      if (hasStored) {
                        iconData = MyIcons.cloudDoneOutlined;
                        color = context.appColor(AppColor.mediaForeground);
                      } else {
                        iconData = MyIcons.cloudOutlined;
                        color = context.appColor(AppColor.mediaForeground);
                      }
                  }

                  return Positioned(
                    bottom: 6,
                    right: 6,
                    child: MyIcon(
                      iconData,
                      color: color,
                      size: 16,
                      shadows: [
                        Shadow(
                          color: context.appColor(AppColor.mediaScrim),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      );
    }

    // Fires when the finger goes down, before the tap gesture is decided,
    // so the full image is decoding while the tap completes and the viewer
    // opens. A swipe starting here only costs one decode.
    return Listener(
      onPointerDown: widget.selectionMode || !widget.precacheOnPress
          ? null
          : (_) => precacheMediaForViewer(media, source: 'memory tap'),
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: widget.activeMediaIdNotifier != null
            ? ValueListenableBuilder<String?>(
                valueListenable: widget.activeMediaIdNotifier!,
                builder: (context, activeId, _) {
                  final isActive = activeId == null || activeId == mediaId;
                  return buildHero(
                    isActive ? mediaId : '${mediaId}_grid_inactive',
                  );
                },
              )
            : buildHero(mediaId),
      ),
    );
  }
}

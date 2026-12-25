import 'dart:async';
import 'dart:io';

import 'package:flutter_blurhash/flutter_blurhash.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/memory_item.model.dart';
import 'package:twonly/src/services/memories/memories_cloud.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/viewer_photo.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/video_player_file.helper.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';

class SynchronizedViewerItemComp extends StatefulWidget {
  const SynchronizedViewerItemComp({
    required this.item,
    required this.currentlyViewedMediaIdNotifier,
    required this.onZoomChanged,
    required this.onTap,
    super.key,
  });

  final MemoryItem item;
  final ValueNotifier<String> currentlyViewedMediaIdNotifier;
  final ValueChanged<bool> onZoomChanged;

  /// Called for single taps on a photo, which handles double taps itself.
  final VoidCallback onTap;

  @override
  State<SynchronizedViewerItemComp> createState() =>
      _SynchronizedViewerItemCompState();
}

class _SynchronizedViewerItemCompState
    extends State<SynchronizedViewerItemComp> {
  bool _isDownloading = false;

  /// Looked up once instead of on every build, as each check is a file
  /// system call on the UI thread.
  File? _source;
  File? _thumbnail;

  @override
  void initState() {
    super.initState();
    _lookUpFiles();
    _checkAndDownload();
  }

  @override
  void didUpdateWidget(covariant SynchronizedViewerItemComp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.mediaService.mediaFile.mediaId !=
        widget.item.mediaService.mediaFile.mediaId) {
      _lookUpFiles();
      _checkAndDownload();
    }
  }

  void _lookUpFiles() {
    final media = widget.item.mediaService;
    _source = viewerSourceFile(media);
    _thumbnail = isReadableFile(media.thumbnailPath)
        ? media.thumbnailPath
        : null;
  }

  void _checkAndDownload() {
    final media = widget.item.mediaService;
    if (_source == media.storedPath ||
        media.mediaFile.cloudState != CloudState.uploaded ||
        _isDownloading) {
      return;
    }
    _isDownloading = true;
    unawaited(
      MemoriesCloudService.downloadFromCloud(
        media,
        isThumbnail: false,
      ).then((success) async {
        if (success && mounted) {
          final fullPath = media.storedPath;
          if ((media.mediaFile.type == MediaType.image ||
                  media.mediaFile.type == MediaType.gif) &&
              isReadableFile(fullPath)) {
            // Swaps the thumbnail for the download only once it is decoded.
            await precacheViewerImage(fullPath, source: 'downloaded memory');
          }
        }
        if (mounted) {
          setState(() {
            _isDownloading = false;
            _lookUpFiles();
          });
        }
      }),
    );
  }

  Widget _brokenImage(BuildContext context) {
    return Center(
      child: MyIcon(
        MyIcons.brokenImageOutlined,
        color: context.appColor(AppColor.mediaForegroundMuted),
        size: 64,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final media = item.mediaService.mediaFile;
    final itemMediaId = media.mediaId;
    final source = _source;
    final thumbnail = _thumbnail;
    final isVideo = media.type == MediaType.video;

    final Widget content;
    if (source == null) {
      content = media.blurhash != null
          ? BlurHash(
              hash: media.blurhash!,
              optimizationMode: BlurHashOptimizationMode.approximation,
            )
          : _brokenImage(context);
    } else if (isVideo && source != thumbnail) {
      content = VideoPlayerFileHelper(videoPath: source);
    } else {
      content = ViewerPhotoComp(
        key: ValueKey(source.path),
        file: source,
        // The thumbnail is decoded already for the grid, so it shows in the
        // first frame and matches the end of the opening transition.
        placeholder: thumbnail == null || thumbnail == source
            ? null
            : Image(
                image: FileImage(thumbnail),
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
        errorBuilder: _brokenImage,
        onZoomChanged: widget.onZoomChanged,
        onTap: widget.onTap,
      );
    }

    return Center(
      child: ValueListenableBuilder<String>(
        valueListenable: widget.currentlyViewedMediaIdNotifier,
        builder: (context, activeMediaId, childWidget) {
          if (activeMediaId == itemMediaId) {
            return Hero(
              tag: itemMediaId,
              transitionOnUserGestures: true,
              child: childWidget!,
            );
          }
          return childWidget!;
        },
        child: content,
      ),
    );
  }
}

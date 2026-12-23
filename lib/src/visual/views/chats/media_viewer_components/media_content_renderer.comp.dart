import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/viewer_photo.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/photo_location_overlay.comp.dart';
import 'package:video_player/video_player.dart';

class MediaContentRenderer extends StatefulWidget {
  const MediaContentRenderer({
    required this.currentMedia,
    required this.videoController,
    this.onZoomChanged,
    this.videoFailed = false,
    this.photoLocation,
    super.key,
  });

  final MediaFileService? currentMedia;
  final VideoPlayerController? videoController;

  /// Whether the user has zoomed into the image.
  final ValueChanged<bool>? onZoomChanged;
  final bool videoFailed;

  /// The location filter's map, drawn over the media.
  final PhotoLocationData? photoLocation;

  @override
  State<MediaContentRenderer> createState() => _MediaContentRendererState();
}

class _MediaContentRendererState extends State<MediaContentRenderer> {
  /// The map is placed on the unzoomed image, so it hides while zoomed.
  bool _zoomed = false;
  double? _imageAspectRatio;
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;

  bool get _isImage {
    final type = widget.currentMedia?.mediaFile.type;
    return type == MediaType.image || type == MediaType.gif;
  }

  @override
  void initState() {
    super.initState();
    _resolveImageSize();
  }

  @override
  void didUpdateWidget(covariant MediaContentRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentMedia?.mediaFile.mediaId !=
            widget.currentMedia?.mediaFile.mediaId ||
        (oldWidget.photoLocation == null) != (widget.photoLocation == null)) {
      _zoomed = false;
      _resolveImageSize();
    }
  }

  @override
  void dispose() {
    _stopImageListener();
    super.dispose();
  }

  void _stopImageListener() {
    final listener = _imageListener;
    if (listener != null) _imageStream?.removeListener(listener);
    _imageStream = null;
    _imageListener = null;
  }

  /// Only needed to place the map, so nothing is resolved without one.
  void _resolveImageSize() {
    _stopImageListener();
    _imageAspectRatio = null;
    final media = widget.currentMedia;
    if (widget.photoLocation == null || media == null || !_isImage) return;
    // The image the viewer shows, so this does not decode it a second time
    // at full size.
    final stream = viewerImageProvider(
      media.tempPath,
    ).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      final ratio = info.image.width / info.image.height;
      _stopImageListener();
      if (mounted) setState(() => _imageAspectRatio = ratio);
    }, onError: (_, _) => _stopImageListener());
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final videoController = widget.videoController;
    final currentMedia = widget.currentMedia;
    final videoReady =
        videoController != null && videoController.value.isInitialized;
    final location = widget.photoLocation;
    final aspectRatio = widget.videoFailed
        ? null
        : videoReady
        ? videoController.value.aspectRatio
        : _isImage
        ? _imageAspectRatio
        : null;
    return Stack(
      children: [
        if (widget.videoFailed)
          const Positioned.fill(
            child: Center(child: MyIcon(MyIcons.brokenImageOutlined, size: 64)),
          )
        else if (videoReady)
          Positioned.fill(
            child: Center(
              child: AspectRatio(
                aspectRatio: videoController.value.aspectRatio,
                child: VideoPlayer(videoController),
              ),
            ),
          )
        else if (currentMedia != null && _isImage)
          Positioned.fill(
            child: ViewerPhotoComp(
              key: ValueKey(currentMedia.mediaFile.mediaId),
              file: currentMedia.tempPath,
              // Nothing while the image decodes, which takes a moment at
              // most: the loader is for media that is still downloading.
              onZoomChanged: (zoomed) {
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                widget.onZoomChanged?.call(zoomed);
              },
              errorBuilder: (context) => Center(
                child: MyIcon(
                  MyIcons.brokenImageOutlined,
                  color: context.appColor(AppColor.mediaForegroundMuted),
                  size: 64,
                ),
              ),
            ),
          ),
        if (location != null && aspectRatio != null && !_zoomed)
          Positioned.fill(
            child: PhotoLocationOverlay(
              key: ValueKey(currentMedia?.mediaFile.mediaId),
              location: location,
              mediaAspectRatio: aspectRatio,
            ),
          ),
      ],
    );
  }
}

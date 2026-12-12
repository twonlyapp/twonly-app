import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';

/// Decoded images shown full screen are kept at screen size, so the cache
/// fits this many of them next to the grid thumbnails.
const int viewerImageCacheBytes = 256 << 20;

/// How far beyond screen size the zoomed version of an image is decoded.
/// Photos from the gallery can have 48 megapixels, which would take about
/// 200 MB decoded and more than the whole image cache.
const int _detailFactor = 3;

/// The screen in physical pixels, short edge first. The app is portrait
/// only, so this stays the same and so does every cache key built from it.
(int, int) _screenBox() {
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  final view = dispatcher.implicitView ?? dispatcher.views.first;
  final size = view.physicalSize;
  return (
    max(1, size.shortestSide.round()),
    max(1, size.longestSide.round()),
  );
}

/// The image as a full screen viewer shows it: decoded to fit the screen
/// instead of at the size of the file. Decoding a camera photo at full size
/// takes a few hundred milliseconds and far more memory than the screen can
/// show. Precaching and showing an image have to use this same provider, as
/// the target size is part of the cache key.
ImageProvider viewerImageProvider(File file) {
  final (width, height) = _screenBox();
  return ResizeImage(
    FileImage(file),
    width: width,
    height: height,
    policy: ResizeImagePolicy.fit,
  );
}

/// The image decoded for zooming in, at most a few times the screen size.
ImageProvider viewerDetailImageProvider(File file) {
  final (width, height) = _screenBox();
  return ResizeImage(
    FileImage(file),
    width: width * _detailFactor,
    height: height * _detailFactor,
    policy: ResizeImagePolicy.fit,
  );
}

/// Whether [viewerImageProvider] has the image decoded already, so a viewer
/// can show it in its first frame.
bool isViewerImageCached(File file) {
  Object? key;
  // The key of a file image is computed synchronously.
  unawaited(
    viewerImageProvider(
      file,
    ).obtainKey(ImageConfiguration.empty).then((value) => key = value),
  );
  final resolved = key;
  if (resolved == null) return false;
  final status = PaintingBinding.instance.imageCache.statusForKey(resolved);
  return status.keepAlive || status.live;
}

/// Decodes [file] the way a full screen viewer shows it, so opening it does
/// not wait for decoding. A failed preload leaves the image available for a
/// later retry. Completes with whether the image could be decoded.
Future<bool> precacheViewerImage(File file, {required String source}) {
  final provider = viewerImageProvider(file);
  final completer = Completer<bool>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (image, _) {
      if (!completer.isCompleted) completer.complete(true);
      // Give callers until the end of the frame to listen to the stream
      // themselves, otherwise the image can drop out of the cache before.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        image.dispose();
        stream.removeListener(listener);
      }, debugLabel: 'precacheViewerImage.removeListener');
    },
    onError: (error, stackTrace) {
      stream.removeListener(listener);
      Log.warn('Could not precache image in $source', error, stackTrace);
      unawaited(provider.evict());
      if (!completer.isCompleted) completer.complete(false);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

/// Whether a file is there and has content, in a single stat call.
bool isReadableFile(File file) {
  final stat = file.statSync();
  return stat.type != FileSystemEntityType.notFound && stat.size > 0;
}

/// The file a memory is viewed from: the stored copy, else the received one,
/// else only the thumbnail. Null when none of them is on the device.
File? viewerSourceFile(MediaFileService media) {
  if (isReadableFile(media.storedPath)) return media.storedPath;
  if (isReadableFile(media.tempPath)) return media.tempPath;
  if (isReadableFile(media.thumbnailPath)) return media.thumbnailPath;
  return null;
}

/// Starts decoding [media] for the full screen viewer, for example when a
/// finger goes down on its thumbnail: the tap only completes about 100 ms
/// later, and the opening transition hides the rest of the decode.
void precacheMediaForViewer(MediaFileService media, {required String source}) {
  final type = media.mediaFile.type;
  if (type != MediaType.image && type != MediaType.gif) return;
  final file = viewerSourceFile(media);
  if (file == null || isViewerImageCached(file)) return;
  unawaited(precacheViewerImage(file, source: source));
}

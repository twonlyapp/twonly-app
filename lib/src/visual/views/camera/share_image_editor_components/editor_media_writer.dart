import 'dart:typed_data';

import 'package:flutter/scheduler.dart';

import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/editor_layer_stack.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/background.layer.dart';

/// Turns the edited layer stack into the files the upload/gallery code expects.
///
/// * images and gifs are written to [MediaFileService.originalPath]
/// * videos keep their original file and get the edits written next to them as
///   [MediaFileService.overlayImagePath]
class EditorMediaWriter {
  EditorMediaWriter({
    required this.mediaService,
    required this.layerStack,
    required this.screenshotController,
    required this.gifSource,
    required this.requestRebuild,
  });

  final MediaFileService mediaService;
  final EditorLayerStack layerStack;
  final ScreenshotController screenshotController;

  /// Gifs are not edited, their bytes are taken as they came in.
  final ScreenshotImageHelper? gifSource;

  /// Rebuilds the editor and waits until the change is on screen. Needed to
  /// hide the per-layer action buttons before taking the screenshot.
  final void Function() requestRebuild;

  MediaFile get media => mediaService.mediaFile;

  /// Renders the visible layers into a single image.
  Future<ScreenshotImageHelper?> captureEditedImage(double pixelRatio) async {
    final unmodified = layerStack.unmodifiedBackgroundImage;
    if (unmodified != null) return unmodified;

    return captureCanvasImage(pixelRatio);
  }

  /// Always captures the canvas as currently rendered. Unlike
  /// [captureEditedImage], this deliberately bypasses the original-image fast
  /// path because tools such as the eyedropper and sticker cutout work in
  /// logical canvas coordinates.
  Future<ScreenshotImageHelper?> captureCanvasImage(double pixelRatio) async {
    layerStack.setCustomButtonsVisible(visible: false);
    requestRebuild();

    try {
      // The frame without editor controls has been painted once this
      // completes, and the capture renders that frame's layers.
      await SchedulerBinding.instance.endOfFrame;
      final capture = await screenshotController.capture(
        pixelRatio: pixelRatio,
      );
      if (capture == null) {
        Log.warn('screenshotController did not return image bytes');
        return null;
      }
      return await _overBackground(capture, pixelRatio);
    } finally {
      layerStack.setCustomButtonsVisible(visible: true);
      requestRebuild();
    }
  }

  /// A screenshot taken before the photo reached the screen would be
  /// transparent where the photo belongs. Painting the photo underneath from
  /// memory rules that out and leaves a complete screenshot unchanged.
  Future<ScreenshotImageHelper> _overBackground(
    ScreenshotImageHelper capture,
    double pixelRatio,
  ) async {
    final captured = capture.image;
    final background = layerStack.background;
    final photo = background?.image.image?.image;
    final canvasSize = screenshotController.size;
    if (captured == null || photo == null || canvasSize == null) {
      return capture;
    }
    try {
      final composed = await composeOverBackground(
        capture: captured,
        canvasSize: canvasSize,
        pixelRatio: pixelRatio,
        background: photo,
        transform: background!.transform.value,
      );
      captured.dispose();
      return ScreenshotImageHelper(image: composed);
    } on Object catch (error, stackTrace) {
      Log.error(
        'Could not paint the photo under the editor screenshot',
        error: error,
        stackTrace: stackTrace,
      );
      return capture;
    }
  }

  /// Writes the edited media to disk, replacing any previously written
  /// temporary/overlay files.
  Future<ScreenshotImageHelper?> storeImageAsOriginal(double pixelRatio) async {
    Uint8List? gifBytes;
    ScreenshotImageHelper? image;
    if (media.type == MediaType.gif) {
      gifBytes = await gifSource?.getBytes();
    } else {
      // Captured before waiting for the draft: the editor may be covered by
      // the next view soon, and the capture needs it on screen.
      image = await captureEditedImage(pixelRatio);
      if (image != null) {
        await image.getBytes();
      }
    }

    // The draft writes the same file, so it must not land after the export.
    await _draftWrite;

    _deleteStaleFiles();

    if (media.type == MediaType.gif) {
      if (gifBytes != null) {
        await mediaService.originalPath.writeAsBytes(gifBytes);
      }
      return image;
    }

    if (image == null) return null;
    final bytes = await image.getBytes();
    if (bytes == null) {
      Log.warn('imageBytes are empty');
      return null;
    }
    if (media.type == MediaType.image || media.type == MediaType.gif) {
      await mediaService.originalPath.writeAsBytes(bytes);
    } else if (media.type == MediaType.video) {
      await mediaService.overlayImagePath.writeAsBytes(bytes);
    } else {
      Log.error('MediaType not supported: ${media.type}');
    }
    return image;
  }

  void _deleteStaleFiles() {
    if (mediaService.overlayImagePath.existsSync()) {
      mediaService.overlayImagePath.deleteSync();
    }
    if (mediaService.tempPath.existsSync()) {
      mediaService.tempPath.deleteSync();
    }
    if (mediaService.originalPath.existsSync() &&
        media.type == MediaType.image) {
      mediaService.originalPath.deleteSync();
    }
  }

  Future<void>? _draftWrite;

  /// Persists the unedited image in the background so it can be restored as a
  /// draft in case the app is restarted while the editor is open. A camera
  /// photo first has to be PNG encoded, which is too slow to wait for before
  /// the editor becomes usable. [storeImageAsOriginal] waits for it.
  ///
  /// A later draft (the HQ photo replacing the screenshot) is written after
  /// the earlier one, so the earlier one can never land on top of it.
  void storeAsDraft(ScreenshotImageHelper screenshotImage) {
    final previous = _draftWrite;
    _draftWrite = previous == null
        ? _writeDraft(screenshotImage)
        : previous.then((_) => _writeDraft(screenshotImage));
  }

  Future<void> _writeDraft(ScreenshotImageHelper screenshotImage) async {
    try {
      final imageBytes = await screenshotImage.getBytes();
      if (imageBytes == null || imageBytes.isEmpty) {
        Log.warn('Could not store editor draft: image bytes are empty');
        return;
      }
      await mediaService.originalPath.writeAsBytes(imageBytes);
    } on Object catch (error, stackTrace) {
      Log.warn('Could not store editor draft', error, stackTrace);
    }
  }
}

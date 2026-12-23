import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/helpers/media_view_sizing.helper.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_last_frame.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/dual_camera.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';

class MainCameraPreview extends StatelessWidget {
  const MainCameraPreview({
    required this.mainCameraController,
    super.key,
  });

  final MainCameraController mainCameraController;

  @override
  Widget build(BuildContext context) {
    final dualPreview = mainCameraController.dualCameraPreview;
    if (dualPreview != null) {
      return DualCameraPreviewView(
        mainCameraController: mainCameraController,
        preview: dualPreview,
      );
    }
    if (mainCameraController.cameraController == null ||
        !mainCameraController.cameraController!.value.isInitialized) {
      // The camera is still opening: its last frame stands in.
      return const Positioned.fill(
        child: MediaViewSizingHelper(
          bottomNavigation: SizedBox.shrink(),
          child: Stack(
            children: [
              AspectRatio(aspectRatio: 9 / 16, child: CameraLastFrameView()),
            ],
          ),
        ),
      );
    }
    return Positioned.fill(
      child: MediaViewSizingHelper(
        bottomNavigation: const SizedBox.shrink(),
        child: Stack(
          children: [
            Screenshot(
              controller: mainCameraController.screenshotController,
              child: AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: mainCameraController
                          .cameraController!
                          .value
                          .previewSize!
                          .height,
                      height: mainCameraController
                          .cameraController!
                          .value
                          .previewSize!
                          .width,
                      child: CameraPreview(
                        key: mainCameraController.cameraPreviewKey,
                        mainCameraController.cameraController!,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!mainCameraController.isSharePreviewIsShown)
              AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: mainCameraController
                          .cameraController!
                          .value
                          .previewSize!
                          .height,
                      height: mainCameraController
                          .cameraController!
                          .value
                          .previewSize!
                          .width,
                      child: Stack(
                        children: [
                          if (mainCameraController.qrCodePain != null)
                            Positioned.fill(
                              child: mainCameraController.qrCodePain!,
                            ),
                          if (mainCameraController.focusPointOffset != null)
                            Positioned(
                              top:
                                  mainCameraController.focusPointOffset!.dy -
                                  40,
                              left:
                                  mainCameraController.focusPointOffset!.dx -
                                  40,
                              child: Container(
                                height: 80,
                                width: 80,
                                clipBehavior: Clip.antiAliasWithSaveLayer,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: context.appColor(
                                      AppColor.mediaForegroundMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // Over the preview until it shows live frames, then faded out.
            // Outside the screenshot, so it is never in a photo.
            AspectRatio(
              aspectRatio: 9 / 16,
              child: IgnorePointer(
                child: _LastFrameCover(
                  livePreview: mainCameraController.livePreview,
                  // The editor lies over the paused preview meanwhile.
                  hidden: mainCameraController.isSharePreviewIsShown,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [CameraLastFrameView] while the preview is not live. It shows at once
/// when the preview stops and fades out when live frames arrive.
class _LastFrameCover extends StatelessWidget {
  const _LastFrameCover({required this.livePreview, required this.hidden});

  final ValueListenable<bool> livePreview;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: livePreview,
      builder: (context, live, child) => AnimatedOpacity(
        opacity: live || hidden ? 0 : 1,
        duration: live ? const Duration(milliseconds: 220) : Duration.zero,
        curve: Curves.easeOut,
        child: child,
      ),
      child: const CameraLastFrameView(),
    );
  }
}

/// Both cameras at once: one fills the preview, the other sits small in the
/// top left corner. Each photo is taken from the large one, one shutter press
/// per camera, so both are taken at the full preview size.
class DualCameraPreviewView extends StatelessWidget {
  const DualCameraPreviewView({
    required this.mainCameraController,
    required this.preview,
    super.key,
  });

  /// Share of the preview's width the inset camera takes.
  static const insetWidthFactor = 0.3;

  final MainCameraController mainCameraController;
  final DualCameraPreview preview;

  @override
  Widget build(BuildContext context) {
    final mc = mainCameraController;
    final main = mc.dualFrontIsMain ? preview.front : preview.back;
    final inset = mc.dualFrontIsMain ? preview.back : preview.front;
    return Positioned.fill(
      child: MediaViewSizingHelper(
        bottomNavigation: const SizedBox.shrink(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final insetWidth = constraints.maxWidth * insetWidthFactor;
            return Stack(
              children: [
                Screenshot(
                  controller: mc.screenshotController,
                  child: AspectRatio(
                    aspectRatio: 9 / 16,
                    child: _CoveredStream(stream: main),
                  ),
                ),
                // Between the two photos the first one takes this corner.
                if (mc.dualFirstShot == null)
                  Positioned(
                    left: 12,
                    top: 12,
                    child: SizedBox(
                      key: mc.dualInsetKey,
                      width: insetWidth,
                      height: insetWidth * 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: _CoveredStream(stream: inset),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A camera stream filling its box, cut to the box's aspect ratio.
class _CoveredStream extends StatelessWidget {
  const _CoveredStream({required this.stream});

  final DualCameraStream stream;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox.fromSize(
          size: stream.uprightSize,
          child: stream.build(),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/face_filter_carousel.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/face_filter_hint.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_components/zoom_tutorial_overlay.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/zoom_selector.dart';

class CameraBottomControls extends StatelessWidget {
  const CameraBottomControls({
    required this.mainController,
    required this.faceFilterController,
    required this.isVideoRecording,
    required this.videoRecordingLocked,
    required this.keyTriggerButton,
    required this.keyLockButton,
    required this.onTakePicture,
    required this.onPickFromMemories,
    required this.updateScaleFactor,
    required this.onStopVideoRecording,
    super.key,
  });

  final MainCameraController mainController;
  final FaceFilterCarouselController faceFilterController;
  final bool isVideoRecording;
  final bool videoRecordingLocked;
  final GlobalKey keyTriggerButton;
  final GlobalKey keyLockButton;
  final VoidCallback onTakePicture;
  final VoidCallback onPickFromMemories;
  final Future<void> Function(double) updateScaleFactor;
  final VoidCallback onStopVideoRecording;

  MainCameraController get mc => mainController;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 30,
      left: 0,
      right: 0,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Column(
          children: [
            if (mc.faceFiltersAvailable)
              const Padding(
                padding: EdgeInsets.only(bottom: 14),
                child: FaceFilterHint(),
              ),
            if (mc.cameraController?.value.isInitialized == true &&
                mc.selectedCameraDetails.isZoomAble &&
                !isVideoRecording)
              SizedBox(
                width: 120,
                child: CameraZoomButtons(
                  key: mc.zoomButtonKey,
                  scaleFactor: mc.selectedCameraDetails.scaleFactor,
                  updateScaleFactor: updateScaleFactor,
                  selectCamera: mc.selectCamera,
                  selectedCameraDetails: mc.selectedCameraDetails,
                  controller: mc.cameraController!,
                ),
              ),
            const SizedBox(height: 30),
            if (mc.faceFiltersAvailable)
              // Only around this row: everywhere else on the camera a swipe to
              // the side switches between the home view's pages.
              ValueListenableBuilder<bool>(
                valueListenable: mc.pinchZoomActive,
                builder: (context, pinching, row) => FaceFilterSwipeArea(
                  controller: faceFilterController,
                  enabled: !pinching,
                  child: row!,
                ),
                child: FaceFilterCarousel(
                  controller: faceFilterController,
                  selected: mc.faceFilter,
                  onSelected: mc.selectFaceFilter,
                  isVideoRecording: isVideoRecording,
                  leading: _buildLeft(context),
                  shutter: _buildShutterButton(context),
                ),
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildLeft(context),
                  _buildShutterButton(context),
                  const SizedBox(width: 80),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeft(BuildContext context) => isVideoRecording
      ? _buildLockOrStopButton(context)
      : _buildSideButtonLeft(context);

  Widget _buildLockOrStopButton(BuildContext context) {
    if (videoRecordingLocked) {
      // Show stop button
      return GestureDetector(
        onTap: onStopVideoRecording,
        child: Container(
          key: keyLockButton,
          height: 50,
          width: 80,
          padding: const EdgeInsets.all(2),
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: context.appColor(AppColor.recording),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ),
      );
    } else {
      // Show animated lock icon (slide here to lock)
      return _AnimatedLockButton(keyLockButton: keyLockButton);
    }
  }

  Widget _buildSideButtonLeft(BuildContext context) {
    return GestureDetector(
      onTap: onPickFromMemories,
      child: Align(
        child: Container(
          height: 50,
          width: 80,
          padding: const EdgeInsets.all(2),
          child: Center(
            child: MyIcon(
              MyIcons.mediaLibrary,
              color: context.appColor(AppColor.mediaForeground),
              size: 25,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShutterButton(BuildContext context) {
    return StreamBuilder(
      stream: userService.onUserUpdated,
      builder: (context, snapshot) {
        return ZoomTutorialOverlay(
          hasZoomed: userService.currentUser.hasZoomed,
          child: GestureDetector(
            onTap: onTakePicture,
            key: keyTriggerButton,
            child: Align(
              child: Container(
                height: 100,
                width: 100,
                clipBehavior: Clip.antiAliasWithSaveLayer,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 7,
                    color: isVideoRecording
                        ? context.appColor(AppColor.recording)
                        : context.appColor(AppColor.mediaForeground),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AnimatedLockButton extends StatefulWidget {
  const _AnimatedLockButton({required this.keyLockButton});

  final GlobalKey keyLockButton;

  @override
  State<_AnimatedLockButton> createState() => _AnimatedLockButtonState();
}

class _AnimatedLockButtonState extends State<_AnimatedLockButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnim;
  late Animation<double> _opacityAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _scaleAnim = Tween<double>(begin: 0.85, end: 1.15).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
    _opacityAnim = Tween<double>(begin: 0.5, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Opacity(
          opacity: _opacityAnim.value,
          child: Transform.scale(
            scale: _scaleAnim.value,
            child: child,
          ),
        );
      },
      child: Container(
        key: widget.keyLockButton,
        height: 50,
        width: 80,
        padding: const EdgeInsets.all(2),
        child: Center(
          child: MyIcon(
            MyIcons.lockOutlineRounded,
            color: context.appColor(AppColor.mediaForeground),
            size: 25,
          ),
        ),
      ),
    );
  }
}

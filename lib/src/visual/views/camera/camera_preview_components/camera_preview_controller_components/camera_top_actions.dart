import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_view.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/action_button.dart';

class CameraTopActions extends StatelessWidget {
  const CameraTopActions({
    required this.selectedCameraDetails,
    required this.hasAudioPermission,
    required this.onSwitchCamera,
    required this.onToggleFlash,
    required this.hqImagesOn,
    required this.onToggleHqImages,
    required this.onRequestMicrophone,
    required this.dualCameraSupported,
    required this.dualCameraOn,
    required this.onToggleDualCamera,
    super.key,
  });

  final SelectedCameraDetails selectedCameraDetails;
  final bool hasAudioPermission;
  final VoidCallback onSwitchCamera;
  final VoidCallback onToggleFlash;

  /// Whether the shutter takes HQ photos: switched on, with a plan that
  /// includes them.
  final bool hqImagesOn;
  final VoidCallback onToggleHqImages;
  final VoidCallback onRequestMicrophone;

  /// Whether the device has a back and a front camera, which offers the
  /// dual camera.
  final bool dualCameraSupported;
  final bool dualCameraOn;
  final VoidCallback onToggleDualCamera;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: 5,
      top: 0,
      child: Container(
        alignment: Alignment.bottomCenter,
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              ActionButton(
                Icons.repeat_rounded,
                tooltipText: context.lang.switchFrontAndBackCamera,
                onPressed: onSwitchCamera,
              ),
              if (dualCameraSupported)
                ActionButton(
                  FontAwesomeIcons.pictureInPicture,
                  tooltipText: context.lang.toggleDualCamera,
                  color: dualCameraOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  onPressed: onToggleDualCamera,
                ),
              // The dual camera shows the preview without flash or HQ photos.
              if (!dualCameraOn) ...[
                ActionButton(
                  selectedCameraDetails.isFlashOn
                      ? Icons.flash_on_rounded
                      : Icons.flash_off_rounded,
                  tooltipText: context.lang.toggleFlashLight,
                  color: selectedCameraDetails.isFlashOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  onPressed: onToggleFlash,
                ),
                ActionButton(
                  hqImagesOn ? Icons.hd_rounded : Icons.hd_outlined,
                  tooltipText: context.lang.toggleHqImages,
                  color: hqImagesOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  onPressed: onToggleHqImages,
                ),
              ],
              if (!hasAudioPermission)
                ActionButton(
                  Icons.mic_off_rounded,
                  color: context.appColor(AppColor.mediaForegroundMuted),
                  tooltipText: 'Allow microphone access for video recording.',
                  onPressed: onRequestMicrophone,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

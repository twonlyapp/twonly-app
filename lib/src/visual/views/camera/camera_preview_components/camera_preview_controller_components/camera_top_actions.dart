import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_view.dart';
import 'package:twonly/src/visual/views/camera/media_icons.dart';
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
                MediaIcons.switchCamera,
                tooltipText: context.lang.switchFrontAndBackCamera,
                onPressed: onSwitchCamera,
              ),
              if (dualCameraSupported)
                ActionButton(
                  MediaIcons.dualCamera(on: dualCameraOn),
                  tooltipText: context.lang.toggleDualCamera,
                  color: dualCameraOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  onPressed: onToggleDualCamera,
                ),
              // The dual camera shows the preview without flash or HQ photos.
              if (!dualCameraOn) ...[
                ActionButton(
                  MediaIcons.flash(on: selectedCameraDetails.isFlashOn),
                  tooltipText: context.lang.toggleFlashLight,
                  color: selectedCameraDetails.isFlashOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  onPressed: onToggleFlash,
                ),
                ActionButton(
                  MediaIcons.hd(on: hqImagesOn),
                  color: hqImagesOn
                      ? context.appColor(AppColor.mediaForeground)
                      : context.appColor(AppColor.mediaForegroundMuted),
                  tooltipText: context.lang.toggleHqImages,
                  onPressed: onToggleHqImages,
                ),
              ],
              if (!hasAudioPermission)
                ActionButton(
                  MediaIcons.microphoneOff,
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

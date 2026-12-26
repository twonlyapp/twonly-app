import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/camera_preview_controller_view.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/action_button.dart';

class QrCodeScannerView extends StatefulWidget {
  const QrCodeScannerView({
    this.contact,
    this.openToVerify = false,
    super.key,
  });

  final Contact? contact;
  final bool openToVerify;

  @override
  State<QrCodeScannerView> createState() => QrCodeScannerViewState();
}

class QrCodeScannerViewState extends State<QrCodeScannerView> {
  final MainCameraController _mainCameraController = MainCameraController();

  @override
  void initState() {
    super.initState();
    _mainCameraController.setState = () {
      if (mounted) setState(() {});
    };
    _mainCameraController.onVerificationSuccessDismissed = (contact) {
      if (!mounted) return;
      if (widget.openToVerify && widget.contact != null) {
        KeyVerificationService.closeVerificationFlows(context);
      } else {
        Navigator.pop(context);
      }
    };
    Permission.camera.isGranted.then((hasPermission) {
      if (hasPermission && mounted) {
        AppState.hasCameraPermissions = true;
        unawaited(_mainCameraController.selectCamera(0, true));
      }
    });
  }

  @override
  void dispose() {
    _mainCameraController.setState = null;
    _mainCameraController.closeCamera();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          MainCameraPreview(
            mainCameraController: _mainCameraController,
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: _mainCameraController.onDoubleTap,
              onTapDown: _mainCameraController.onTapDown,
            ),
          ),
          Positioned.fill(
            child: CameraPreviewControllerView(
              mainController: _mainCameraController,
              hideControllers: true,
              isVisible: true,
            ),
          ),
          if (widget.openToVerify)
            Positioned(
              left: 16,
              right: 16,
              bottom: MediaQuery.paddingOf(context).bottom + 20,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.appColor(AppColor.mediaScrim),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  widget.contact != null
                      ? context.lang.qrScannerVerifyUserHint(
                          getContactDisplayName(widget.contact!),
                        )
                      : context.lang.qrScannerVerifyHint,
                  style: TextStyle(
                    color: context.appColor(AppColor.mediaForeground),
                    fontSize: 14,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          // Always-visible back button so the user can exit regardless of
          // camera state (e.g. during init or after init failure).
          Positioned(
            left: 5,
            top: MediaQuery.paddingOf(context).top + 10,
            child: ActionButton(
              MyIcons.close,
              tooltipText: context.lang.close,
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ],
      ),
    );
  }
}

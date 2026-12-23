import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/src/services/permission_requests.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class PermissionHandlerView extends StatefulWidget {
  const PermissionHandlerView({
    required this.onSuccess,
    this.triggerPermissionRequest = true,
    super.key,
  });

  final Function onSuccess;
  final bool triggerPermissionRequest;

  @override
  PermissionHandlerViewState createState() => PermissionHandlerViewState();
}

Future<bool> checkPermissions() async {
  if (!await Permission.camera.isGranted) {
    return false;
  }
  return true;
}

class PermissionHandlerViewState extends State<PermissionHandlerView>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _isSuccessTriggered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(milliseconds: 500), (timer) async {
      await _checkAndTriggerSuccess();
    });
    if (widget.triggerPermissionRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _requestPermissions();
      });
    }
  }

  @override
  void didUpdateWidget(PermissionHandlerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.triggerPermissionRequest &&
        !oldWidget.triggerPermissionRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _requestPermissions();
      });
    }
  }

  Future<void> _requestPermissions() async {
    if (!mounted) return;
    try {
      await permissionServices();
      if (await checkPermissions()) {
        _handleSuccess();
      }
    } catch (e) {
      Log.error(e);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkAndTriggerSuccess();
    }
  }

  Future<void> _checkAndTriggerSuccess() async {
    if (!mounted) return;
    if (_isSuccessTriggered) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return;
    }
    try {
      if (await checkPermissions()) {
        _handleSuccess();
      }
    } catch (e) {
      Log.error(e);
    }
  }

  void _handleSuccess() {
    if (!mounted || _isSuccessTriggered) return;
    _isSuccessTriggered = true;
    _timer?.cancel();
    unawaited(UserService.update((u) => u.requestedAudioPermission = true));
    // ignore: avoid_dynamic_calls
    widget.onSuccess();
  }

  Future<Map<Permission, PermissionStatus>> permissionServices() async {
    final statuses = await requestPermissions([
      Permission.camera,
      Permission.microphone,
      Permission.notification,
    ]);

    if (mounted && statuses[Permission.camera]?.isPermanentlyDenied == true) {
      await openAppSettings();
    }

    return statuses;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: 100,
                right: 100,
                top: 100,
                bottom: 50,
              ),
              child: Text(
                context.lang.cameraPermissionsBody,
                textAlign: TextAlign.center,
              ),
            ),
            MyButton(
              variant: MyButtonVariant.primaryMiddle,
              onPressed: () async {
                try {
                  await permissionServices();
                  if (await checkPermissions()) {
                    _handleSuccess();
                  }
                } catch (e) {
                  Log.error(e);
                }
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const MyIcon(MyIcons.permCameraMic, size: 18),
                  const SizedBox(width: 8),
                  Text(context.lang.cameraPermissionsRequestButton),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

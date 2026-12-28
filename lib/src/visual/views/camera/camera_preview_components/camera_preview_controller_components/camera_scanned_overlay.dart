import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/services/intent/links.intent.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/camera_preview_components/main_camera_controller.dart';
import 'package:url_launcher/url_launcher.dart';

class CameraScannedOverlay extends StatelessWidget {
  const CameraScannedOverlay({
    required this.mainController,
    super.key,
  });

  final MainCameraController mainController;

  @override
  Widget build(BuildContext context) {
    // Lies over the camera's top actions: it takes up room, and with it
    // their taps, only while there is a scanned URL to show.
    final url = mainController.scannedUrl;
    if (url == null || url.isEmpty) return const SizedBox.shrink();
    return Positioned(
      right: 8,
      top: 170,
      child: SizedBox(
        width: 150,
        child: _buildScannedUrlTile(context, url),
      ),
    );
  }

  Widget _buildScannedUrlTile(BuildContext context, String url) {
    return GestureDetector(
      onTap: () async {
        final uri = Uri.parse(url);
        // A shared profile picture has a profile link, which opens in the app.
        if (await handleIntentUrl(context, uri)) return;
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      },
      child: Container(
        padding: const EdgeInsets.all(8),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: context.color.surfaceContainer,
        ),
        child: Row(
          children: [
            Text(
              substringBy(url, 25),
              style: const TextStyle(fontSize: 8),
            ),
            Expanded(child: Container()),
            Expanded(child: Container()),
            ColoredBox(
              color: Colors.transparent,
              child: MyIcon(
                MyIcons.iosShareRounded,
                color: context.color.onSurface,
                size: 17,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

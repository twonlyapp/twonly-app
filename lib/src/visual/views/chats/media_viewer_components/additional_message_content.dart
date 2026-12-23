import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/model/protobuf/client/generated/data.pb.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:url_launcher/url_launcher.dart';

class AdditionalMessageContent extends StatelessWidget {
  const AdditionalMessageContent(this.message, {super.key});

  final StoredMessage message;

  @override
  Widget build(BuildContext context) {
    if (message.additionalMessageData == null) return Container();
    try {
      final data = AdditionalMessageData.fromBuffer(
        message.additionalMessageData!,
      );

      switch (data.type) {
        case AdditionalMessageData_Type.LINK:
          if (!data.link.startsWith('http://') &&
              !data.link.startsWith('https://')) {
            return Container();
          }
          return Positioned(
            bottom: 150,
            right: 0,
            left: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  icon: const MyIcon(MyIcons.iosShareRounded),
                  onPressed: () => launchUrl(
                    Uri.parse(data.link),
                    mode: LaunchMode.externalApplication,
                  ),
                  label: Text(
                    substringBy(
                      data.link
                          .replaceAll('http://', '')
                          .replaceAll('https://', ''),
                      30,
                    ),
                  ),
                ),
              ],
            ),
          );
        // ignore: no_default_cases
        default:
      }
      // ignore: empty_catches
    } catch (e) {}
    return Container();
  }
}

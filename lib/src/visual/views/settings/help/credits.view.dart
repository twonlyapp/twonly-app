import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/cached_network_image.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/filters/stickers.dart';
import 'package:url_launcher/url_launcher.dart';

class UrlListTitle extends StatelessWidget {
  const UrlListTitle({
    required this.title,
    required this.url,
    super.key,
    this.leading,
    this.subtitle,
  });
  final String? title;
  final String url;
  final String? subtitle;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: leading,
      title: (title != null) ? Text(title!) : null,
      subtitle: subtitle == null ? null : Text(subtitle!),
      onTap: () async {
        await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        );
      },
      trailing: const MyIcon(MyIcons.openInNew, size: 15),
    );
  }
}

class CreditsView extends StatefulWidget {
  const CreditsView({super.key});

  @override
  State<CreditsView> createState() => _CreditsViewState();
}

class _CreditsViewState extends State<CreditsView> {
  List<Sticker> sticker = [];

  @override
  void initState() {
    super.initState();
    unawaited(initAsync());
  }

  Future<void> initAsync() async {
    sticker = (await getStickerIndex()).where((x) => x.source != '').toList();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsHelpCredits),
      ),
      body: ListView(
        children: [
          const UrlListTitle(
            title: 'Animated Emoji',
            subtitle: 'CC BY 4.0',
            url: 'https://googlefonts.github.io/noto-emoji-animation/',
          ),
          const UrlListTitle(
            title: 'Sticker background removal: U²-Net-P',
            subtitle: 'Apache-2.0 · Xuebin Qin and contributors',
            url: 'https://github.com/xuebinqin/U-2-Net',
          ),
          const Divider(),
          if (sticker.isNotEmpty)
            const ListTile(
              title: Center(
                child: Text(
                  'Filters',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ...sticker.map(
            (x) => UrlListTitle(
              leading: SizedBox(
                height: 50,
                width: 50,
                child: CachedNetworkImage(
                  imageUrl: 'https://twonly.eu/${x.imageSrc}',
                ),
              ),
              title: '',
              url: x.source,
            ),
          ),
        ],
      ),
    );
  }
}

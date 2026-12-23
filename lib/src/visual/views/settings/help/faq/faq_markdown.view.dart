import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/contact_name.dart';

class FaqMarkdownView extends StatelessWidget {
  const FaqMarkdownView({
    required this.markdown,
    required this.title,
    super.key,
  });

  final String title;
  final String markdown;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(substringBy(title, 30)),
      ),
      // flutter_markdown_plus still reads its colors from Flutter's own theme.
      // ignore: deprecated_member_use
      body: MaterialUiCompatibilityBridge(
        child: Markdown(
          data: markdown,
          padding: const EdgeInsets.only(
            top: 16,
            left: 16,
            right: 16,
            bottom: 40,
          ),
        ),
      ),
    );
  }
}

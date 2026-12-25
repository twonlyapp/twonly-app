import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';

/// Asks for a single text value in a bottom sheet. Pops with the trimmed
/// text, or null on cancel.
Future<String?> showTextInputSheet(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? description,
  Widget? leading,
  String initialText = '',
  String? hintText,
  List<TextInputFormatter>? inputFormatters,
  TextCapitalization textCapitalization = TextCapitalization.none,
  int maxLines = 1,
}) {
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.color.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => _TextInputSheet(
      title: title,
      confirmLabel: confirmLabel,
      description: description,
      leading: leading,
      initialText: initialText,
      hintText: hintText,
      inputFormatters: inputFormatters,
      textCapitalization: textCapitalization,
      maxLines: maxLines,
    ),
  );
}

class _TextInputSheet extends StatefulWidget {
  const _TextInputSheet({
    required this.title,
    required this.confirmLabel,
    required this.description,
    required this.leading,
    required this.initialText,
    required this.hintText,
    required this.inputFormatters,
    required this.textCapitalization,
    required this.maxLines,
  });

  final String title;
  final String confirmLabel;
  final String? description;
  final Widget? leading;
  final String initialText;
  final String? hintText;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final int maxLines;

  @override
  State<_TextInputSheet> createState() => _TextInputSheetState();
}

class _TextInputSheetState extends State<_TextInputSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _text => _controller.text.trim();

  void _submit() {
    if (_text.isEmpty) return;
    Navigator.pop(context, _text);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final colors = context.color;
    final textTheme = Theme.of(context).textTheme;
    final multiline = widget.maxLines > 1;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(height: 12),
              ],
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (widget.description != null) ...[
                const SizedBox(height: 8),
                Text(
                  widget.description!,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              MyInput(
                controller: _controller,
                autofocus: true,
                hintText: widget.hintText,
                inputFormatters: widget.inputFormatters,
                textCapitalization: widget.textCapitalization,
                minLines: multiline ? 3 : null,
                maxLines: widget.maxLines,
                keyboardType: multiline ? TextInputType.multiline : null,
                onChanged: (_) => setState(() {}),
                onSubmitted: multiline ? null : (_) => _submit(),
              ),
              const SizedBox(height: 24),
              OverflowBar(
                alignment: MainAxisAlignment.center,
                spacing: 12,
                overflowSpacing: 8,
                overflowAlignment: OverflowBarAlignment.center,
                children: [
                  MyButton(
                    variant: MyButtonVariant.secondaryMiddle,
                    onPressed: () => Navigator.pop(context),
                    child: Text(lang.cancel),
                  ),
                  MyButton(
                    variant: MyButtonVariant.primaryMiddle,
                    onPressed: _text.isNotEmpty ? _submit : null,
                    child: Text(widget.confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

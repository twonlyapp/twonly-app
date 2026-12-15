import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/glass_circle.comp.dart';
import 'package:twonly/src/visual/components/height_reporter.comp.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground, selectedIconColor;
import 'package:twonly/src/visual/components/mention_decoration.dart';
import 'package:twonly/src/visual/components/mention_editing_controller.dart';
import 'package:twonly/src/visual/components/mention_suggestions.dart';
import 'package:twonly/src/visual/components/spring_press.comp.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';

/// The reply field over a photo or video: the chat composer's frosted glass
/// pill and send button, floating over the media without a bar behind them.
class MediaViewerMessageInput extends StatelessWidget {
  const MediaViewerMessageInput({
    required this.controller,
    required this.safeAreaBottomPadding,
    required this.onSubmitted,
    required this.onSendPressed,
    this.group,
    this.focusNode,
    this.onHeight,
    super.key,
  });

  final TextEditingController controller;
  final double safeAreaBottomPadding;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onSendPressed;
  final Group? group;
  final FocusNode? focusNode;

  /// Told the input's height whenever it changes, for example when the text
  /// runs onto another line, so what sits above it can follow.
  final ValueChanged<double>? onHeight;

  /// How far above the bottom of the viewer the input sits: on top of the
  /// keyboard while it is open, else at the bottom.
  static double bottomOffsetOf(
    BuildContext context,
    double safeAreaBottomPadding,
  ) {
    final keyboardBottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return keyboardBottomInset > safeAreaBottomPadding
        ? keyboardBottomInset - safeAreaBottomPadding
        : 0.0;
  }

  // The same measures as the chat composer, so the two look alike.
  static const _controlSize = 44.0;
  static const _lineHeight = 24.0;
  static const _fontSize = 17.0;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: bottomOffsetOf(context, safeAreaBottomPadding),
      left: 0,
      right: 0,
      child: HeightReporter(
        onHeight: (height) => onHeight?.call(height),
        child: _buildContent(context),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    // One shared backdrop for the pill and the button, as in the composer.
    return BackdropGroup(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (group != null &&
                focusNode != null &&
                controller is MentionEditingController)
              MentionSuggestions(
                group: group!,
                controller: controller as MentionEditingController,
                focusNode: focusNode!,
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _buildInputPill(context)),
                const SizedBox(width: 8),
                _buildSendButton(context),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputPill(BuildContext context) {
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      // Wraps onto more lines, but the return key still sends.
      textInputAction: TextInputAction.send,
      minLines: 1,
      maxLines: 4,
      cursorColor: context.color.onSurface,
      onSubmitted: onSubmitted,
      onTapOutside: unfocusOnTapOutside,
      style: const TextStyle(
        fontSize: _fontSize,
        height: _lineHeight / _fontSize,
      ),
      strutStyle: const StrutStyle(
        fontSize: _fontSize,
        height: _lineHeight / _fontSize,
        forceStrutHeight: true,
      ),
      decoration: InputDecoration(
        hintText: context.lang.chatListDetailInput,
        // The hint is laid out on its own, without the strut, and would
        // otherwise make the empty field taller than the button.
        hintStyle: const TextStyle(height: _lineHeight / _fontSize),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: (_controlSize - _lineHeight) / 2,
        ),
        border: InputBorder.none,
      ),
    );
    return Stack(
      children: [
        const Positioned.fill(
          child: FrostedBackground(radius: _controlSize / 2),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _controlSize),
          child: controller is MentionEditingController
              ? MentionInputBackground(
                  controller: controller as MentionEditingController,
                  child: field,
                )
              : field,
        ),
      ],
    );
  }

  Widget _buildSendButton(BuildContext context) {
    return GestureDetector(
      onTap: onSendPressed,
      child: GlassPress(
        child: GlassCircle(
          selected: true,
          icon: FaIcon(
            FontAwesomeIcons.solidPaperPlane,
            size: 18,
            color: selectedIconColor(context),
          ),
        ),
      ),
    );
  }
}

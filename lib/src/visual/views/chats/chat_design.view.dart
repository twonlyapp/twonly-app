import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/chat_design.model.dart';
import 'package:twonly/src/model/message_enums.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/chat_design.service.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/custom_color_picker_dialog.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/pro_badge.element.dart';
import 'package:twonly/src/visual/views/chats/chat_components/chat_design.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages.view.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/chat_list_entry.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/chat_date_chip.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';

/// Picks the bubble colors and the background of one chat. Every choice only
/// changes the preview; the chat itself changes with the button below it.
class ChatDesignView extends StatefulWidget {
  const ChatDesignView({required this.group, super.key});

  final Group group;

  @override
  State<ChatDesignView> createState() => _ChatDesignViewState();
}

class _ChatDesignViewState extends State<ChatDesignView> {
  late final ChatDesign _saved = ChatDesign.parse(widget.group.chatDesign);
  late ChatDesign _draft = _saved;

  /// The path of an image picked here, which is not the chat's yet.
  String? _newImage;
  bool _saving = false;

  @override
  void dispose() {
    // While saving, the image may still be copied; `_apply` removes it then.
    final image = _newImage;
    if (image != null && !_saving) {
      unawaited(CacheCleanupService.discardCopy(image));
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    final path = await Navigator.push(
      context,
      MemoriesPickerView.route(title: context.lang.chatDesignBackground),
    );
    if (path == null || !mounted) return;
    setState(() {
      _newImage = path;
      _draft = _draft.withBackground(
        image: p.basename(path),
        blurImage: _draft.blurImage,
      );
    });
  }

  void _pickPreset(ChatBackgroundPreset? preset) => setState(() {
    _newImage = null;
    _draft = _draft.withBackground(preset: preset);
  });

  Future<void> _apply() async {
    // Back to the default is free, so a design from a former plan can go.
    if (!_draft.isDefault && !ChatDesignService.isAllowed) {
      await context.push(Routes.settingsSubscription);
      return;
    }
    setState(() => _saving = true);
    try {
      await ChatDesignService.save(
        widget.group.groupId,
        _draft,
        newImage: _newImage,
      );
      final image = _newImage;
      if (image != null) unawaited(CacheCleanupService.discardCopy(image));
      if (mounted) Navigator.pop(context);
    } catch (error, stackTrace) {
      Log.error(
        'Could not save the chat design',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      showSnackbar(context, context.lang.errorInternalError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final changed = _draft != _saved || _newImage != null;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(lang.chatDesignTitle)),
            const SizedBox(width: 8),
            const ProBadge(),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: _Preview(
                group: widget.group,
                design: _draft,
                imageFile: _newImage == null ? null : File(_newImage!),
              ),
            ),
            // On a small screen the choices scroll, so the preview stays.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.5,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BubbleColors(
                      key: const ValueKey('chat_design_sent'),
                      title: lang.chatDesignSentBubbles,
                      defaultColor: context.appColor(AppColor.chatBubbleSent),
                      selected: _draft.sentBubble,
                      onSelected: (color) => setState(
                        () => _draft = _draft.withSentBubble(color),
                      ),
                    ),
                    _BubbleColors(
                      key: const ValueKey('chat_design_received'),
                      title: lang.chatDesignReceivedBubbles,
                      defaultColor: context.appColor(
                        AppColor.chatBubbleReceived,
                      ),
                      selected: _draft.receivedBubble,
                      onSelected: (color) => setState(
                        () => _draft = _draft.withReceivedBubble(color),
                      ),
                    ),
                    _buildBackgrounds(context),
                    if (_draft.image != null)
                      CheckboxListTile.adaptive(
                        value: _draft.blurImage,
                        title: Text(lang.chatDesignBlurImage),
                        onChanged: (blur) => setState(
                          () => _draft = _draft.withBackground(
                            image: _draft.image,
                            blurImage: blur ?? false,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: MyButton(
                onPressed: changed ? _apply : null,
                isLoading: _saving,
                child: Text(lang.chatDesignApply),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackgrounds(BuildContext context) {
    final lang = context.lang;
    final brightness = Theme.of(context).brightness;
    final noBackground = _draft.preset == null && _draft.image == null;
    return _SwatchRow(
      key: const ValueKey('chat_design_background'),
      title: lang.chatDesignBackground,
      children: [
        _Swatch(
          label: lang.chatDesignDefault,
          colors: [context.color.surface],
          selected: noBackground,
          onTap: () => _pickPreset(null),
        ),
        _Swatch(
          label: lang.chatDesignImage,
          colors: [context.color.surfaceContainerHigh],
          icon: MyIcons.addPhotoAlternateOutlined,
          selected: _draft.image != null,
          onTap: _pickImage,
        ),
        for (final preset in ChatBackgroundPreset.values)
          _Swatch(
            label: '${lang.chatDesignBackground} ${preset.index + 1}',
            colors: preset.resolve(brightness),
            selected: _draft.image == null && _draft.preset == preset,
            onTap: () => _pickPreset(preset),
          ),
      ],
    );
  }
}

/// A few messages, drawn like those in the chat itself.
class _Preview extends StatelessWidget {
  const _Preview({required this.group, required this.design, this.imageFile});

  final Group group;
  final ChatDesign design;
  final File? imageFile;

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final now = clock.now();
    StoredMessage message(String id, int? sender, String text, int ago) {
      final at = databaseSeconds(now.subtract(Duration(minutes: ago)));
      return StoredMessage(
        groupId: group.groupId,
        messageId: 'chat_design_$id',
        senderId: sender,
        type: MessageType.text.name,
        content: text,
        mediaStored: false,
        mediaReopened: false,
        isDeletedFromSender: false,
        isWidgetMedia: false,
        isStory: false,
        createdAtSeconds: at,
        // Read, so its state needs no lookup in the database.
        openedAtSeconds: at,
        ackByServerSeconds: at,
      );
    }

    final messages = [
      message('received', 0, lang.chatDesignPreviewReceived, 9),
      message('sent', null, lang.chatDesignPreviewSent, 4),
    ];
    return ClipRect(
      child: ChatDesignTheme(
        design: design,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ChatBackground(design: design, imageFile: imageFile),
            // Only to look at: a tap must not act on made up messages.
            IgnorePointer(
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ChatDateChip(item: ChatItem.date(now)),
                    for (final (i, message) in messages.indexed)
                      ChatListEntry(
                        message: message,
                        group: group,
                        prevMessage: i == 0 ? null : messages[i - 1],
                        nextMessage: messages.elementAtOrNull(i + 1),
                        userIdToContact: const {},
                        useSharedData: true,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BubbleColors extends StatelessWidget {
  const _BubbleColors({
    required this.title,
    required this.defaultColor,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final String title;
  final Color defaultColor;

  /// Null for the default color.
  final Color? selected;
  final ValueChanged<Color?> onSelected;

  Future<void> _pickCustom(BuildContext context) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => CustomColorPickerDialog(
        initialColor: selected ?? chatBubblePresets.first,
      ),
    );
    if (picked != null) onSelected(Color(picked));
  }

  @override
  Widget build(BuildContext context) {
    final selected = this.selected;
    final custom = selected != null && !chatBubblePresets.contains(selected);
    return _SwatchRow(
      title: title,
      children: [
        _Swatch(
          label: context.lang.chatDesignDefault,
          colors: [defaultColor],
          selected: selected == null,
          onTap: () => onSelected(null),
        ),
        _Swatch(
          label: context.lang.customColor,
          colors: [
            if (custom) selected else context.color.surfaceContainerHigh,
          ],
          icon: MyIcons.colorizeRounded,
          selected: custom,
          onTap: () => _pickCustom(context),
        ),
        for (final (i, color) in chatBubblePresets.indexed)
          _Swatch(
            label: '$title ${i + 1}',
            colors: [color],
            selected: selected == color,
            onTap: () => onSelected(color),
          ),
      ],
    );
  }
}

class _SwatchRow extends StatelessWidget {
  const _SwatchRow({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.color.onSurfaceVariant,
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Row(children: children),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.colors,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  /// What a screen reader calls it.
  final String label;

  /// One color, or the top and bottom of a gradient.
  final List<Color> colors;
  final MyIcons? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = readableOn(colors.last);
    final icon = this.icon ?? (selected ? MyIcons.checkRounded : null);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              width: 2,
              color: selected ? context.color.primary : Colors.transparent,
            ),
          ),
          child: DecoratedBox(
            decoration: chatBackgroundDecoration(
              colors,
              shape: BoxShape.circle,
            ).copyWith(border: Border.all(color: context.color.outlineVariant)),
            child: icon == null
                ? null
                : Center(child: MyIcon(icon, size: 16, color: foreground)),
          ),
        ),
      ),
    );
  }
}

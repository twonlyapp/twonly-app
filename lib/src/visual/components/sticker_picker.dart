import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/stickers/table.dart';
import 'package:twonly/core/services/stickers.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/stickers/sticker_cache.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/emoji_picker/bottom_action_bar.dart';
import 'package:twonly/src/visual/components/sticker_preview.dialog.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';

class StickerPicker extends StatefulWidget {
  const StickerPicker({
    required this.onStickerSelected,
    this.onEmojiPressed,
    this.selectCreatedSticker = false,
    this.leading,
    this.scrollController,
    super.key,
  });

  final VoidCallback? onEmojiPressed;
  final ValueChanged<LocalSticker> onStickerSelected;
  final bool selectCreatedSticker;

  /// When embedded in a menu, replaces the header and scrolls together with
  /// the stickers.
  final Widget? leading;
  final ScrollController? scrollController;

  @override
  State<StickerPicker> createState() => _StickerPickerState();
}

class _StickerPickerState extends State<StickerPicker> {
  late final Stream<List<LocalSticker>> _stickers = watchCachedStickers();
  bool _creating = false;

  Future<void> _createSticker() async {
    if (_creating) return;
    final draft = await _prepareSticker();
    if (!mounted || draft == null) return;
    final sticker = await showStickerDraftPreview(
      context,
      draft,
      onSave: StickerService.store,
    );
    if (!mounted || sticker == null) return;
    if (widget.selectCreatedSticker) widget.onStickerSelected(sticker);
  }

  Future<StickerOutput?> _prepareSticker() async {
    setState(() => _creating = true);
    String? imagePath;
    try {
      imagePath = await Navigator.of(context).push<String>(
        MemoriesPickerView.route(title: context.lang.createSticker),
      );
      if (!mounted || imagePath == null) return null;
      return await StickerService.prepareFromPath(imagePath);
    } on Object {
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.lang.stickerCreateFailed)),
      );
      return null;
    } finally {
      if (imagePath != null) {
        unawaited(CacheCleanupService.discardCopy(imagePath));
      }
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = context.color;
    return ColoredBox(
      color: color.surfaceContainer,
      child: StreamBuilder<List<LocalSticker>>(
        stream: _stickers,
        builder: (context, snapshot) {
          final isLoading = !snapshot.hasData && !snapshot.hasError;
          final stickers = snapshot.data ?? const <LocalSticker>[];
          final hasStickers = stickers.isNotEmpty;
          final addButton = hasStickers
              ? IconButton(
                  key: const Key('stickerPickerHeaderAdd'),
                  tooltip: context.lang.createSticker,
                  padding: const EdgeInsets.only(bottom: 2),
                  onPressed: _creating ? null : _createSticker,
                  icon: _creating
                      ? const ThreeRotatingDots(size: 22)
                      : MyIcon(
                          MyIcons.addPhotoAlternateOutlined,
                          color: color.secondary,
                        ),
                )
              : null;
          final leading = widget.leading;
          final header = widget.onEmojiPressed != null
              ? PickerBottomBar(
                  backgroundColor: color.surfaceContainer,
                  buttonIconColor: color.secondary,
                  emojiButtonLabel: 'Emoji',
                  stickerButtonLabel: context.lang.sticker,
                  showStickerButton: true,
                  stickerSelected: true,
                  onEmojiButtonPressed: widget.onEmojiPressed,
                  trailing: addButton,
                )
              : SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      const SizedBox(width: 48),
                      Expanded(
                        child: Text(
                          context.lang.stickers,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      SizedBox(width: 48, child: addButton),
                    ],
                  ),
                );
          final grid = SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: leading == null ? 104 : 88,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
          );
          // Without a header, creating a sticker stays reachable as a tile.
          final addTiles = leading != null || !hasStickers ? 1 : 0;
          final tiles = SliverChildBuilderDelegate(
            (context, index) => index < addTiles
                ? _buildAddTile()
                : _buildTile(stickers[index - addTiles]),
            childCount: stickers.length + addTiles,
          );
          const loading = Center(child: ThreeRotatingDots(size: 26));
          if (leading != null) {
            return CustomScrollView(
              controller: widget.scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: leading),
                if (isLoading)
                  const SliverToBoxAdapter(child: loading)
                else
                  SliverPadding(
                    padding: const EdgeInsets.all(12),
                    sliver: SliverGrid(gridDelegate: grid, delegate: tiles),
                  ),
              ],
            );
          }
          return Column(
            children: [
              header,
              Expanded(
                child: isLoading
                    ? loading
                    : GridView.custom(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: grid,
                        childrenDelegate: tiles,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAddTile() {
    final color = context.color;
    return Semantics(
      key: const Key('stickerPickerAddTile'),
      button: true,
      label: context.lang.createSticker,
      child: Material(
        color: color.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _creating ? null : _createSticker,
          child: Center(
            child: _creating
                ? const ThreeRotatingDots(size: 26)
                : MyIcon(
                    MyIcons.addPhotoAlternateOutlined,
                    color: color.primary,
                    size: 32,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildTile(LocalSticker sticker) {
    return Semantics(
      button: true,
      label: context.lang.sticker,
      child: InkWell(
        key: ValueKey(sticker.contentHash),
        borderRadius: BorderRadius.circular(12),
        onTap: () => widget.onStickerSelected(sticker),
        onLongPress: () => showStickerPreview(
          context,
          StickerService.fromLocal(sticker),
          collectionOnly: true,
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Image.memory(
            sticker.webp,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }
}

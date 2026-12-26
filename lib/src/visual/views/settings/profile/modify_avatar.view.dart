import 'dart:async';
import 'dart:math';

import 'package:avatar_maker/avatar_maker.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/stickers/table.dart';
import 'package:twonly/core/services/avatars.dart';
import 'package:twonly/core/services/stickers.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/sticker_picker.dart';
import 'package:twonly/src/visual/components/sticker_preview.dialog.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/reactive_tap_feedback.element.dart';
import 'package:twonly/src/visual/loader/three_rotating_dots.loader.dart';
import 'package:twonly/src/visual/views/memories/memories_picker.view.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

class ModifyAvatarView extends StatefulWidget {
  const ModifyAvatarView({super.key});

  @override
  State<ModifyAvatarView> createState() => _ModifyAvatarViewState();
}

class _ModifyAvatarViewState extends State<ModifyAvatarView> {
  CustomAvatarInfo? _customAvatar;
  bool _loadingCustomAvatar = true;
  bool _processingCustomAvatar = false;
  bool _updatingAudience = false;

  @override
  void initState() {
    super.initState();
    _loadCustomAvatar();
  }

  Future<void> _loadCustomAvatar() async {
    try {
      final avatar = await RustApi.getCustomAvatar();
      if (mounted) setState(() => _customAvatar = avatar);
    } finally {
      if (mounted) setState(() => _loadingCustomAvatar = false);
    }
  }

  Future<void> _chooseCustomAvatar() async {
    if (_processingCustomAvatar) return;
    final path = await Navigator.of(context).push<String>(
      MemoriesPickerView.route(
        title: context.lang.customAvatarChooseSource,
      ),
    );
    if (!mounted || path == null) return;
    setState(() => _processingCustomAvatar = true);
    StickerOutput? cutout;
    try {
      cutout = await StickerService.prepareFromPath(path);
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.lang.customAvatarCreateFailed)),
        );
      }
    } finally {
      unawaited(CacheCleanupService.discardCopy(path));
      if (mounted) setState(() => _processingCustomAvatar = false);
    }
    if (!mounted || cutout == null) return;
    await _confirmCustomAvatar(cutout);
  }

  Future<void> _chooseStickerAvatar() async {
    if (_processingCustomAvatar) return;
    final sticker = await showModalBottomSheet<LocalSticker>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.color.surfaceContainer,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: 400,
          child: StickerPicker(
            selectCreatedSticker: true,
            onStickerSelected: (sticker) => Navigator.pop(context, sticker),
          ),
        ),
      ),
    );
    if (!mounted || sticker == null) return;
    await _confirmCustomAvatar(StickerService.draftFromLocal(sticker));
  }

  /// Shows the cutout in its final circle so the user can turn it upright
  /// before it replaces the current photo avatar.
  Future<void> _confirmCustomAvatar(StickerOutput cutout) async {
    final avatar = await showStickerDraftPreview(
      context,
      cutout,
      avatar: true,
      onSave: (cutout) => RustApi.createCustomAvatarFromSticker(
        webp: cutout.webp,
        acceptedContactsOnly: _customAvatar?.acceptedContactsOnly ?? true,
      ),
    );
    if (!mounted || avatar == null) return;
    setState(() => _customAvatar = avatar);
    userService.triggerUserUpdate();
  }

  Future<void> _removeCustomAvatar() async {
    if (_processingCustomAvatar) return;
    setState(() => _processingCustomAvatar = true);
    try {
      final avatar = await RustApi.removeCustomAvatar();
      if (!mounted) return;
      setState(() => _customAvatar = avatar);
      userService.triggerUserUpdate();
    } finally {
      if (mounted) setState(() => _processingCustomAvatar = false);
    }
  }

  Future<void> _setCustomAvatarAudience(bool acceptedContactsOnly) async {
    if (_updatingAudience) return;
    setState(() => _updatingAudience = true);
    try {
      final avatar = await RustApi.setCustomAvatarAudience(
        acceptedContactsOnly: acceptedContactsOnly,
      );
      if (mounted) setState(() => _customAvatar = avatar);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.lang.errorInternalError)),
      );
    } finally {
      if (mounted) setState(() => _updatingAudience = false);
    }
  }

  Future<void> _openAvatarMaker() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (context) => const SvgAvatarEditorView()),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.lang.settingsProfileCustomizeAvatar),
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
            children: [
              _buildPublicSection(context),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Divider(height: 1),
              ),
              _buildPersonalSection(context),
            ],
          ),
          if (_processingCustomAvatar)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x66000000),
                child: Center(child: ThreeRotatingDots(size: 36)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPublicSection(BuildContext context) {
    final svg = userService.currentUser.avatarSvg;
    final hasAvatar = svg != null && svg.isNotEmpty;
    return Column(
      children: [
        _SectionHeader(
          title: context.lang.customAvatarSvgTab,
          description: context.lang.customAvatarSvgExplanation,
        ),
        const SizedBox(height: 20),
        _AvatarCircle(
          size: 150,
          emptyIcon: MyIcons.tagFaces,
          onTap: _openAvatarMaker,
          child: hasAvatar
              ? SvgPicture.string(
                  svg,
                  width: 150,
                  height: 150,
                  renderingStrategy: RenderingStrategy.raster,
                )
              : null,
        ),
        const SizedBox(height: 20),
        MyButton(
          variant: hasAvatar
              ? MyButtonVariant.secondaryMiddle
              : MyButtonVariant.primaryMiddle,
          onPressed: _openAvatarMaker,
          child: Text(
            hasAvatar
                ? context.lang.customAvatarCustomize
                : context.lang.customAvatarCreateSvg,
          ),
        ),
      ],
    );
  }

  Widget _buildPersonalSection(BuildContext context) {
    final avatar = _customAvatar;
    final hasPhoto = avatar?.webp != null;
    final busy = _processingCustomAvatar;
    return Column(
      children: [
        _SectionHeader(
          title: context.lang.customAvatarPhotoTab,
          description: context.lang.customAvatarExplanation,
        ),
        const SizedBox(height: 20),
        if (_loadingCustomAvatar)
          const SizedBox.square(
            dimension: 150,
            child: Center(child: ThreeRotatingDots(size: 32)),
          )
        else
          _AvatarCircle(
            size: 150,
            emptyIcon: MyIcons.imageOutlined,
            onTap: busy ? null : _chooseCustomAvatar,
            child: hasPhoto
                ? Image.memory(avatar!.webp!, fit: BoxFit.contain)
                : null,
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: MyButton(
                variant: MyButtonVariant.secondaryMiddle,
                onPressed: busy ? null : _chooseStickerAvatar,
                child: Text(context.lang.stickers),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MyButton(
                variant: hasPhoto
                    ? MyButtonVariant.secondaryMiddle
                    : MyButtonVariant.primaryMiddle,
                onPressed: busy ? null : _chooseCustomAvatar,
                child: Text(
                  hasPhoto
                      ? context.lang.customAvatarReplace
                      : context.lang.customAvatarCreate,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
        if (hasPhoto) ...[
          const SizedBox(height: 4),
          MyButton(
            variant: MyButtonVariant.text,
            onPressed: busy ? null : _removeCustomAvatar,
            child: Text(context.lang.customAvatarRemove),
          ),
        ],
        const SizedBox(height: 24),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            context.lang.customAvatarAudience,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: context.color.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _AudienceToggle(
          acceptedContactsOnly: avatar?.acceptedContactsOnly ?? true,
          onChanged: _updatingAudience || _loadingCustomAvatar
              ? null
              : _setCustomAvatarAudience,
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Text(
          description,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(
            color: context.color.onSurfaceVariant,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

/// An avatar in its circle with a small badge to edit it. Without [child] it
/// shows an inviting empty state: a dashed outline to fill and a plus.
class _AvatarCircle extends StatelessWidget {
  const _AvatarCircle({
    required this.size,
    required this.emptyIcon,
    required this.onTap,
    required this.child,
  });

  final double size;
  final MyIcons emptyIcon;
  final VoidCallback? onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final empty = child == null;
    return ReactiveTapFeedback(
      onTap: onTap,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: empty
                  ? CustomPaint(
                      painter: _DashedCirclePainter(
                        color: colors.outlineVariant,
                      ),
                      child: Center(
                        child: MyIcon(
                          emptyIcon,
                          size: size * 0.26,
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    )
                  : ClipOval(
                      child: ColoredBox(
                        color: colors.surfaceContainerHigh,
                        child: child,
                      ),
                    ),
            ),
            PositionedDirectional(
              end: size * 0.02,
              bottom: size * 0.02,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: empty
                      ? colors.primary
                      : colors.surfaceContainerHighest,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 3),
                ),
                child: Center(
                  child: MyIcon(
                    empty ? MyIcons.add : MyIcons.edit,
                    size: 15,
                    color: empty ? colors.onPrimary : colors.onSurface,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.0;
    const dashes = 36;
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    const sweep = 2 * pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedCirclePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Two options side by side; the chosen one is raised.
class _AudienceToggle extends StatelessWidget {
  const _AudienceToggle({
    required this.acceptedContactsOnly,
    required this.onChanged,
  });

  final bool acceptedContactsOnly;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final options = [
      (true, context.lang.customAvatarAcceptedOnly),
      (false, context.lang.customAvatarEveryone),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (final (value, label) in options)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onChanged == null || value == acceptedContactsOnly
                    ? null
                    : () => onChanged!(value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == acceptedContactsOnly
                        ? colors.surfaceContainerHighest
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: value == acceptedContactsOnly
                          ? FontWeight.bold
                          : FontWeight.w500,
                      color: value == acceptedContactsOnly
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Editor for the public avatar everyone sees, without the photo avatar.
class SvgAvatarEditorView extends StatefulWidget {
  const SvgAvatarEditorView({super.key});

  @override
  State<SvgAvatarEditorView> createState() => _SvgAvatarEditorViewState();
}

class _SvgAvatarEditorViewState extends State<SvgAvatarEditorView> {
  late final _CustomAvatarMakerController _avatarMakerController;

  @override
  void initState() {
    super.initState();
    final svg = userService.currentUser.avatarSvg;
    _avatarMakerController = svg != null && svg.isNotEmpty
        ? _CustomAvatarMakerController(svg: svg)
        : _CustomAvatarMakerController.defaultAvatar();
  }

  @override
  void dispose() {
    _avatarMakerController.dispose();
    super.dispose();
  }

  Future<void> _updateUserAvatar(String svg) async {
    await UserService.update(
      (user) => user
        ..avatarSvg = svg
        ..avatarCounter = user.avatarCounter + 1,
    );
  }

  Future<void> _storeAvatarAndExit() async {
    await _avatarMakerController.saveAvatarSVG();
    final svg = _avatarMakerController.getAvatarSVGSync();
    await _updateUserAvatar(svg);
    if (mounted) Navigator.pop(context, true);
  }

  Future<bool?> _showBackDialog() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.lang.avatarSaveChanges),
        actions: [
          FilledButton(
            onPressed: _storeAvatarAndExit,
            child: Text(context.lang.avatarSaveChangesStore),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.lang.avatarSaveChangesDiscard),
          ),
        ],
      ),
    );
  }

  AvatarMakerThemeData _theme(BuildContext context) {
    final colors = context.color;
    return AvatarMakerThemeData(
      boxDecoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      unselectedTileDecoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      selectedTileDecoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.15),
        border: Border.all(color: colors.primary, width: 2),
        borderRadius: BorderRadius.circular(12),
      ),
      selectedIconColor: colors.primary,
      unselectedIconColor: colors.onSurfaceVariant.withValues(alpha: 0.6),
      primaryBgColor: colors.surface,
      secondaryBgColor: colors.surfaceContainerLow,
      labelTextStyle: TextStyle(
        color: colors.onSurface,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_avatarMakerController.getAvatarSVGSync() !=
            userService.currentUser.avatarSvg) {
          final shouldPop = await _showBackDialog() ?? false;
          if (context.mounted && shouldPop) Navigator.pop(context);
        } else {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(context.lang.customAvatarSvgTab)),
        body: Center(
          child: SingleChildScrollView(
            child: Column(
              children: [
                RepaintBoundary(
                  child: AvatarMakerAvatar(
                    radius: 130,
                    backgroundColor: Colors.transparent,
                    controller: _avatarMakerController,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      MyButton(
                        variant: MyButtonVariant.primaryDense,
                        onPressed: _storeAvatarAndExit,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const MyIcon(
                              MyIcons.save,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(context.lang.avatarSaveChangesStore),
                          ],
                        ),
                      ),
                      MyButton(
                        variant: MyButtonVariant.secondaryDense,
                        onPressed:
                            _avatarMakerController.randomizedSelectedOptions,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const MyIcon(MyIcons.shuffle, size: 16),
                            const SizedBox(width: 6),
                            Text(context.lang.avatarCustomizeRandomize),
                          ],
                        ),
                      ),
                      MyButton(
                        variant: MyButtonVariant.secondaryDense,
                        onPressed: _avatarMakerController.restoreState,
                        onLongPress: _avatarMakerController.clearCustomizations,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const MyIcon(
                              MyIcons.undo,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(context.lang.avatarCustomizeReset),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 30),
                  child: AvatarMakerCustomizer(
                    scaffoldWidth: min(
                      600,
                      MediaQuery.of(context).size.width * 0.95,
                    ),
                    theme: _theme(context),
                    controller: _avatarMakerController,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomAvatarMakerController extends NonPersistentAvatarMakerController {
  _CustomAvatarMakerController({
    required super.svg,
  }) : _initialSvg = svg,
       super.fromSvg() {
    _initialOptions = Map.from(selectedOptions);
  }

  _CustomAvatarMakerController.defaultAvatar() : _initialSvg = '', super() {
    _initialOptions = Map.from(defaultSelectedOptions);
  }

  final String _initialSvg;
  late final Map<PropertyCategoryIds, PropertyItem> _initialOptions;
  List<CustomizedPropertyCategory>? _customPropertyCategories;

  void clearCustomizations() {
    selectedOptions = Map.from(defaultSelectedOptions);
    updatePreview();
  }

  @override
  List<CustomizedPropertyCategory> get propertyCategories {
    var list = _customPropertyCategories;
    if (list == null) {
      list = super.propertyCategories.map((category) {
        return CustomizedPropertyCategory(
          id: category.id,
          name: category.name,
          iconFile: category.iconFile,
          properties: category.properties,
          defaultValue: category.defaultValue,
        );
      }).toList();
      _customPropertyCategories = list;
    }
    return list;
  }

  @override
  List<CustomizedPropertyCategory> get displayedPropertyCategories {
    final order = [
      PropertyCategoryIds.SkinColor,
      PropertyCategoryIds.EyeType,
      PropertyCategoryIds.EyebrowType,
      PropertyCategoryIds.Nose,
      PropertyCategoryIds.MouthType,
      PropertyCategoryIds.HairStyle,
      PropertyCategoryIds.HairColor,
      PropertyCategoryIds.FacialHairType,
      PropertyCategoryIds.FacialHairColor,
      PropertyCategoryIds.OutfitType,
      PropertyCategoryIds.OutfitColor,
      PropertyCategoryIds.Accessory,
    ];
    return (propertyCategories.where((c) => order.contains(c.id)).toList()
      ..sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id))));
  }

  @override
  Future<RestoredData> performRestore() async {
    final restoredSvg = _initialSvg.isNotEmpty ? _initialSvg : drawAvatarSVG();
    return RestoredData(
      svg: restoredSvg,
      options: Map.from(_initialOptions),
    );
  }
}

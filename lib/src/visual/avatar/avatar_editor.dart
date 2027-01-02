import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

import 'avatar_options.dart';
import 'avatar_svg.dart';

class AvatarEditorController extends ChangeNotifier {
  AvatarEditorController({String? svg}) : _original = readAvatarOptions(svg);

  final AvatarOptions _original;
  late AvatarOptions _options = _original;
  late String _preview = avatarSvg(_options);

  String get preview => _preview;
  bool get hasChanges => !mapEquals(_options, _original);
  Enum selected(AvatarPart part) => _options[part]!;

  void select(AvatarPart part, Enum choice) {
    if (!part.choices.contains(choice)) {
      throw ArgumentError.value(choice, part.name);
    }
    _replace({..._options, part: choice});
  }

  void _replace(AvatarOptions options) {
    if (mapEquals(options, _options)) return;
    _options = options;
    _preview = avatarSvg(options);
    notifyListeners();
  }

  void reset() => _replace(_original);
  void clear() => _replace(readAvatarOptions(null));

  void randomize() {
    final random = Random();
    Enum pick(AvatarPart part) {
      // Let the face and haircut show through on most rolls.
      final skip = switch (part) {
        AvatarPart.browColor || AvatarPart.facialHairColor => true,
        AvatarPart.headwear ||
        AvatarPart.accessories ||
        AvatarPart.piercing ||
        AvatarPart.lipstick ||
        AvatarPart.eyeMakeup ||
        AvatarPart.hairEffect ||
        AvatarPart.earrings ||
        AvatarPart.facialHair => random.nextInt(3) != 0,
        _ => false,
      };
      return skip
          ? part.initial
          : part.choices[random.nextInt(part.choices.length)];
    }

    _replace({for (final part in AvatarPart.values) part: pick(part)});
  }

  String thumbnail(AvatarPart part, Enum choice) =>
      avatarThumbnail(_options, part, choice);
}

class AvatarPreview extends StatelessWidget {
  const AvatarPreview({required this.controller, super.key});

  final AvatarEditorController controller;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 260,
    child: Center(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => SvgPicture.string(
          controller.preview,
          height: 208,
          renderingStrategy: RenderingStrategy.raster,
        ),
      ),
    ),
  );
}

extension on AvatarPart {
  String label(AppLocalizations lang) => switch (this) {
    AvatarPart.skin => lang.avatarPartSkin,
    AvatarPart.shape => lang.avatarPartShape,
    AvatarPart.skinDetail => lang.avatarPartSkinDetail,
    AvatarPart.eyes => lang.avatarPartEyes,
    AvatarPart.eyeColor => lang.avatarPartEyeColor,
    AvatarPart.eyeMakeup => lang.avatarPartEyeMakeup,
    AvatarPart.eyebrows => lang.avatarPartEyebrows,
    AvatarPart.browColor => lang.avatarPartBrowColor,
    AvatarPart.nose => lang.avatarPartNose,
    AvatarPart.mouth => lang.avatarPartMouth,
    AvatarPart.lipstick => lang.avatarPartLipstick,
    AvatarPart.hair => lang.avatarPartHair,
    AvatarPart.headwear => lang.avatarPartHeadwear,
    AvatarPart.headwearColor => lang.avatarPartHeadwearColor,
    AvatarPart.hairColor => lang.avatarPartHairColor,
    AvatarPart.hairEffect => lang.avatarPartHairEffect,
    AvatarPart.hairAccent => lang.avatarPartHairAccent,
    AvatarPart.facialHair => lang.avatarPartFacialHair,
    AvatarPart.facialHairColor => lang.avatarPartFacialHairColor,
    AvatarPart.outfit => lang.avatarPartOutfit,
    AvatarPart.outfitColor => lang.avatarPartOutfitColor,
    AvatarPart.accessories => lang.avatarPartGlasses,
    AvatarPart.earrings => lang.avatarPartEarrings,
    AvatarPart.piercing => lang.avatarPartPiercing,
  };
}

const _groups = <(MyIcons, List<AvatarPart>)>[
  (
    MyIcons.avatarSkinTone,
    [AvatarPart.skin, AvatarPart.shape, AvatarPart.skinDetail],
  ),
  (MyIcons.eye, [AvatarPart.eyes, AvatarPart.eyeColor, AvatarPart.eyeMakeup]),
  (MyIcons.avatarEyebrows, [AvatarPart.eyebrows, AvatarPart.browColor]),
  (MyIcons.avatarNose, [AvatarPart.nose]),
  (MyIcons.avatarMouth, [AvatarPart.mouth, AvatarPart.lipstick]),
  (
    MyIcons.avatarHair,
    [AvatarPart.hair, AvatarPart.headwear, AvatarPart.headwearColor],
  ),
  (
    MyIcons.avatarHairColor,
    [AvatarPart.hairColor, AvatarPart.hairEffect, AvatarPart.hairAccent],
  ),
  (MyIcons.avatarBeard, [AvatarPart.facialHair]),
  (MyIcons.avatarBeardColor, [AvatarPart.facialHairColor]),
  (MyIcons.avatarShirt, [AvatarPart.outfit]),
  (MyIcons.avatarShirtColor, [AvatarPart.outfitColor]),
  (
    MyIcons.avatarGlasses,
    [AvatarPart.accessories, AvatarPart.earrings, AvatarPart.piercing],
  ),
];

class AvatarCustomizer extends StatelessWidget {
  const AvatarCustomizer({required this.controller, super.key});

  final AvatarEditorController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final size = MediaQuery.sizeOf(context);
    return DefaultTabController(
      length: _groups.length,
      child: Container(
        width: min(600, size.width * .95),
        height: max(240, size.height * .4),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: .12),
              blurRadius: 10,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Expanded(
              child: TabBarView(
                children: [
                  for (var index = 0; index < _groups.length; index++)
                    _GroupPanel(index: index, controller: controller),
                ],
              ),
            ),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.center,
              labelColor: colors.primary,
              unselectedLabelColor: colors.onSurfaceVariant,
              labelPadding: const EdgeInsets.all(12),
              tabs: [
                for (final (icon, parts) in _groups)
                  MyIcon(
                    icon,
                    size: 24,
                    semanticLabel: parts.first == AvatarPart.accessories
                        ? context.lang.avatarPartAccessories
                        : parts.first.label(context.lang),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupPanel extends StatefulWidget {
  const _GroupPanel({required this.index, required this.controller});
  final int index;
  List<AvatarPart> get parts => _groups[index].$2;
  final AvatarEditorController controller;

  @override
  State<_GroupPanel> createState() => _GroupPanelState();
}

class _GroupPanelState extends State<_GroupPanel> {
  @override
  Widget build(BuildContext context) {
    // Remember the active subcategory without keeping hidden SVG grids alive.
    final storage = PageStorage.of(context);
    final id = widget.parts.first;
    final active =
        storage.readState(context, identifier: id) as AvatarPart? ?? id;
    final tabs = DefaultTabController.of(context);
    final colors = context.color;
    final multi = widget.parts.length > 1;
    final index = widget.index;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
              onPressed: index == 0 ? null : () => tabs.animateTo(index - 1),
              icon: const MyIcon(MyIcons.chevronLeft),
            ),
            for (final part in widget.parts)
              Expanded(
                child: Semantics(
                  selected: multi ? part == active : null,
                  button: multi,
                  child: InkWell(
                    onTap: multi
                        ? () => setState(
                            () => storage.writeState(
                              context,
                              part,
                              identifier: id,
                            ),
                          )
                        : null,
                    child: Container(
                      alignment: Alignment.center,
                      constraints: const BoxConstraints(minHeight: 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: multi && part == active
                                ? colors.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        part.label(context.lang),
                        style: TextStyle(
                          fontSize: multi ? 13 : 15,
                          fontWeight: part == active
                              ? FontWeight.bold
                              : FontWeight.w500,
                          color: part == active
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            IconButton(
              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
              onPressed: index == tabs.length - 1
                  ? null
                  : () => tabs.animateTo(index + 1),
              icon: const MyIcon(MyIcons.chevronRight),
            ),
          ],
        ),
        Expanded(
          child: ColoredBox(
            color: colors.surfaceContainerLow,
            child: _OptionsGrid(part: active, controller: widget.controller),
          ),
        ),
      ],
    );
  }
}

class _OptionsGrid extends StatelessWidget {
  const _OptionsGrid({required this.part, required this.controller});
  final AvatarPart part;
  final AvatarEditorController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, child) => GridView.builder(
        key: PageStorageKey(part),
        primary: false,
        padding: const EdgeInsets.all(8),
        itemCount: part.choices.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 82,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
        ),
        itemBuilder: (context, index) {
          final choice = part.choices[index];
          final selected = controller.selected(part) == choice;
          final hex = switch (choice) {
            EyeColor(:final hex) ||
            SkinColors(:final hex) ||
            HairColors(:final hex) ||
            OutfitColors(:final hex) => hex,
            _ => null,
          };
          final matchHair = choice == ColorLink.MatchHair;
          final empty = choice.name == 'Nothing';
          final label = matchHair
              ? context.lang.avatarPartMatchHair
              : empty
              ? context.lang.avatarPartNothing
              : choice.name;
          return Semantics(
            label: label,
            selected: selected,
            button: true,
            child: InkWell(
              onTap: () => controller.select(part, choice),
              child: Container(
                decoration: BoxDecoration(
                  color: selected
                      ? colors.primary.withValues(alpha: .15)
                      : colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected ? colors.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
                padding: const EdgeInsets.all(4),
                child: matchHair
                    ? ExcludeSemantics(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Flexible(
                              child: FittedBox(
                                child: MyIcon(MyIcons.syncRounded, size: 20),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Flexible(
                              child: FittedBox(
                                child: Text(
                                  label,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : empty
                    ? MyIcon(
                        MyIcons.blockRounded,
                        color: colors.onSurfaceVariant,
                      )
                    : hex != null
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(
                            0xff000000 | int.parse(hex.substring(1), radix: 16),
                          ),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                      )
                    : SvgPicture.string(
                        controller.thumbnail(part, choice),
                        renderingStrategy: RenderingStrategy.raster,
                        excludeFromSemantics: true,
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

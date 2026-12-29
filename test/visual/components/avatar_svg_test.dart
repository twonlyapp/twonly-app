import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/avatar/avatar_editor.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';
import 'package:twonly/src/visual/avatar/avatar_svg.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every choice renders and survives an SVG round trip', () async {
    for (final part in AvatarPart.values) {
      for (final choice in part.choices) {
        final options = readAvatarOptions(null)..[part] = choice;
        final svg = avatarSvg(options);
        expect(readAvatarOptions(svg), options, reason: part.id(choice));
        final picture = await vg.loadPicture(SvgStringLoader(svg), null);
        expect(picture.size.width, 264);
        expect(picture.size.height, 280);
        picture.picture.dispose();
      }
    }
  });

  test('legacy layers preserve choices through edits and reset', () {
    const old = '''
<svg><g id="AvatarMaker">
<g id="SkinColor/Pale"/><g id=" HairStyles/LongStraight2"/>
<g id="HairColor/BrownDark" fill="#4A312C"/>
<g id=" OutfitTypes/BlazerTShirt"/><g id="OutfitColor/Blue"/>
<g id="Eyes/Happy"/><g id="Eyebrows/FlatNatural"/>
<g id="Mouth/Scream-Open"/><g id="Accessories/Kurts"/>
<g id="FacialHair/BeardLight"/><g id="FacialHairColor/Auburn"/>
</g></svg>''';
    final editor = AvatarEditorController(svg: old);
    addTearDown(editor.dispose);
    final initial = editor.preview;
    expect(editor.hasChanges, isFalse);
    expect(readAvatarOptions(initial), {
      ...readAvatarOptions(null),
      AvatarPart.skin: SkinColors.Peach,
      AvatarPart.hair: HairStyles.LongStraight2,
      AvatarPart.hairColor: HairColors.BrownDark,
      AvatarPart.outfit: OutfitTypes.BlazerTShirt,
      AvatarPart.outfitColor: OutfitColors.Blue,
      AvatarPart.eyes: Eyes.Happy,
      AvatarPart.eyebrows: Eyebrows.FlatNatural,
      AvatarPart.nose: Noses.Default,
      AvatarPart.mouth: Mouths.ScreamOpen,
      AvatarPart.accessories: Accessories.Kurt,
      AvatarPart.facialHair: FacialHairTypes.BeardLight,
      AvatarPart.facialHairColor: HairColors.Auburn,
    });
    editor.select(AvatarPart.skinDetail, SkinDetail.Freckles);
    expect(editor.hasChanges, isTrue);
    expect(
      readAvatarOptions(editor.preview)[AvatarPart.skinDetail],
      SkinDetail.Freckles,
    );
    editor.clear();
    expect(editor.preview, avatarSvg({}));
    editor.reset();
    expect(editor.preview, initial);
    expect(editor.hasChanges, isFalse);
  });

  test('legacy bald heads omit the hair layer', () {
    final options = readAvatarOptions('<svg><g id="AvatarMaker"/></svg>');
    expect(options[AvatarPart.hair], HairStyles.Bald);
  });

  test('old hat and freckles become independent choices', () {
    final editor = AvatarEditorController(
      svg: '''
<svg><g id=" HairStyles/WinterHat4"/><g id="HairColor/Blue"/>
<g id="Nose/Freckles"/></svg>''',
    );
    addTearDown(editor.dispose);
    expect(editor.selected(AvatarPart.headwear), Headwear.WinterHat4);
    expect(editor.selected(AvatarPart.headwearColor), ColorLink.MatchHair);
    expect(editor.selected(AvatarPart.hair), HairStyles.Bald);
    expect(editor.selected(AvatarPart.nose), Noses.Default);
    expect(editor.selected(AvatarPart.skinDetail), SkinDetail.Freckles);
    editor
      ..select(AvatarPart.nose, Noses.Angular)
      ..select(AvatarPart.hair, HairStyles.LongDreads);
    final saved = readAvatarOptions(editor.preview);
    expect(saved[AvatarPart.skinDetail], SkinDetail.Freckles);
    expect(saved[AvatarPart.hair], HairStyles.LongDreads);
    expect(saved[AvatarPart.headwear], Headwear.WinterHat4);
    expect(avatarSvg(saved), editor.preview);
  });

  test('brows and beard follow hair until individually overridden', () {
    final editor = AvatarEditorController()
      ..select(AvatarPart.facialHair, FacialHairTypes.BeardLight)
      ..select(AvatarPart.hairColor, HairColors.Blue);
    addTearDown(editor.dispose);
    // Compare the actual artwork independently of the layer identifiers.
    String drawing() => editor.preview.split('</defs>').last;
    final blue = drawing();
    editor
      ..select(AvatarPart.browColor, HairColors.Blue)
      ..select(AvatarPart.facialHairColor, HairColors.Blue);
    expect(drawing(), blue);
    editor.select(AvatarPart.hairColor, HairColors.Red);
    expect(drawing(), contains('stroke="${HairColors.Blue.hex}"'));
    expect(drawing(), contains('fill="${HairColors.Blue.hex}"'));
    editor.select(AvatarPart.browColor, ColorLink.MatchHair);
    expect(drawing(), contains('stroke="${HairColors.Red.hex}"'));
    expect(drawing(), contains('fill="${HairColors.Blue.hex}"'));
    final restored = AvatarEditorController(svg: editor.preview)
      ..select(AvatarPart.hairColor, HairColors.Green);
    addTearDown(restored.dispose);
    expect(restored.preview, contains('stroke="${HairColors.Green.hex}"'));
    expect(restored.preview, contains('fill="${HairColors.Blue.hex}"'));
  });

  test('covered hair and stacked accessories survive a save', () async {
    final options = readAvatarOptions(null)
      ..addAll({
        AvatarPart.hair: HairStyles.Long,
        AvatarPart.headwear: Headwear.Hijab,
        AvatarPart.hairEffect: HairEffect.Split,
        AvatarPart.hairAccent: HairColors.Purple,
        AvatarPart.earrings: Earrings.Hoops,
        AvatarPart.piercing: Piercing.NoseRing,
        AvatarPart.accessories: Accessories.Round,
      });
    final restored = readAvatarOptions(avatarSvg(options));
    expect(restored, options);
    restored[AvatarPart.headwear] = Headwear.BucketHat;
    final svg = avatarSvg(restored);
    expect(svg, contains('url(#brim)'));
    expect(svg, contains('url(#accent)'));
    expect(svg, contains(HairColors.Purple.hex));
    final picture = await vg.loadPicture(SvgStringLoader(svg), null);
    picture.picture.dispose();
    for (final part in [
      AvatarPart.earrings,
      AvatarPart.piercing,
      AvatarPart.accessories,
    ]) {
      final without = avatarSvg({...restored, part: part.initial});
      expect(without.split('</defs>').last, isNot(svg.split('</defs>').last));
    }
  });
}

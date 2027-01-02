// The enum names are persisted in SVG layer IDs. Keep their original spelling.
// ignore_for_file: constant_identifier_names

enum SkinColors {
  Tanned('#ECA06C'),
  Yellow('#F6C56F'),
  White('#FFE0C8'),
  Peach('#F6B58E'),
  Brown('#C9825D'),
  DarkBrown('#995639'),
  Black('#673C32'),
  Porcelain('#FAD3C5'),
  Honey('#DFA174'),
  Umber('#814838');

  const SkinColors(this.hex);
  final String hex;
}

enum HairColors {
  Auburn('#AE5334'),
  Black('#292331'),
  Blonde('#C58A45'),
  BlondeGolden('#F1C466'),
  Brown('#794539'),
  BrownDark('#492E32'),
  PastelPink('#F399AC'),
  Platinum('#F5DFC2'),
  Red('#DC4C39'),
  SilverGray('#D5D6DE'),
  DarkGray('#424355'),
  LightGray('#8492A9'),
  Purple('#7952BC'),
  Fuchsia('#CB3980'),
  Blue('#396CC7'),
  Green('#237269');

  const HairColors(this.hex);
  final String hex;
}

enum OutfitColors {
  Black('#272938'),
  LightBlue('#68C8EE'),
  Blue('#4876E8'),
  DarkBlue('#28477B'),
  LightGray('#DBDFE9'),
  Gray('#858697'),
  Heather('#44536B'),
  PastelBlue('#97BFFB'),
  PastelGreen('#8CDAC4'),
  PastelOrange('#FFBA87'),
  PastelRed('#F8A4B8'),
  PastelYellow('#FFE387'),
  Pink('#FB6099'),
  Red('#F35750'),
  White('#FFFAF1'),
  Green('#258368'),
  Purple('#8057D5'),
  Fuchsia('#CE3B83'),
  Orange('#FB743D'),
  Lemon('#CDDE52');

  const OutfitColors(this.hex);
  final String hex;
}

enum HairStyles {
  Bald,
  Long,
  BobCut,
  Bun,
  LongCurly,
  LongCurvy,
  LongDreads,
  Frida,
  Fro,
  FroWithBand,
  MiaWallace,
  ItsNotShort,
  LongShavedSides,
  LongStraight,
  LongStraight2,
  LongStraightStrand,
  ShortDreads,
  ShortDreads2,
  ShortFrizzle,
  ShortShaggy,
  ShortCurly,
  ShortFlat,
  ShortRound,
  ShortWaved,
  ShortSides,
  ShortCaesar,
  ShortCaesarSides,
}

enum Headwear {
  Nothing,
  BaseballCap,
  BucketHat,
  Hat,
  Hijab,
  Eyepatch,
  Turban,
  WinterHat1,
  WinterHat2,
  WinterHat3,
  WinterHat4,
}

enum Eyes {
  Closed,
  Cry,
  Default,
  Dizzy,
  EyeRoll,
  Happy,
  Hearts,
  Side,
  Surprised,
  Wink,
  WinkWacky,
  Squint,
}

enum Eyebrows {
  Angry,
  AngryNatural,
  Default,
  DefaultNatural,
  FlatNatural,
  FrownNatural,
  RaisedExcited,
  RaisedExcitedNatural,
  SadConcerned,
  SadConcernedNatural,
  UnibrowNatural,
  UpDown,
  UpDownNatural,
}

enum Noses { Default, Button, Angular }

enum FaceShape { Oval, Round, Square, Narrow }

enum SkinDetail { Nothing, Blush, Freckles, BeautyMark, Scar }

enum EyeColor {
  Dark('#282132'),
  Brown('#985939'),
  Blue('#419ADA'),
  Green('#409871'),
  Hazel('#BA8B38'),
  Gray('#8194A5');

  const EyeColor(this.hex);
  final String hex;
}

enum HairEffect { Solid, Highlights, Split, Ombre }

enum ColorLink { MatchHair }

enum Earrings { Nothing, Studs, Hoops, Dangling }

enum Piercing { Nothing, NoseRing, Septum, Eyebrow }

enum EyeMakeup { Nothing, Eyeliner, Eyeshadow, Both }

enum Lipstick {
  Nothing(''),
  Rose('#D2406B'),
  Red('#C3293C'),
  Plum('#873B69'),
  Coral('#EB6455');

  const Lipstick(this.hex);
  final String hex;
}

enum Mouths {
  Concerned,
  Default,
  Disbelief,
  Eating,
  Grimace,
  ScreamOpen,
  Sad,
  Serious,
  Smile,
  Tongue,
  Twinkle,
  Vomit,
}

enum FacialHairTypes {
  Nothing,
  FullBeard,
  BeardLight,
  Stubble,
  Goatee,
  ChinBeard,
  MoustacheFancy,
  MoustacheMagnum,
}

enum OutfitTypes {
  BlazerTShirt,
  BlazerSweater,
  CollarSweater,
  GraphicShirt,
  Hoodie,
  Overall,
  ShirtCrewNeck,
  ShirtScoopNeck,
  ShirtVNeck,
}

enum Accessories {
  Nothing,
  Kurt,
  Glasses,
  PrescriptionGlasses,
  Round,
  Sunglasses,
  Wayfarers,
}

enum AvatarPart {
  skin('SkinColor', SkinColors.values, SkinColors.Brown),
  shape('FaceShape', FaceShape.values, FaceShape.Oval),
  skinDetail('SkinDetail', SkinDetail.values, SkinDetail.Blush),
  eyes('Eyes', Eyes.values, Eyes.Default),
  eyeColor('EyeColor', EyeColor.values, EyeColor.Dark),
  eyeMakeup('EyeMakeup', EyeMakeup.values, EyeMakeup.Nothing),
  eyebrows('Eyebrows', Eyebrows.values, Eyebrows.Default),
  browColor('BrowColor', [
    ColorLink.MatchHair,
    ...HairColors.values,
  ], ColorLink.MatchHair),
  nose('Nose', Noses.values, Noses.Default),
  mouth('Mouth', Mouths.values, Mouths.Smile),
  lipstick('Lipstick', Lipstick.values, Lipstick.Nothing),
  hair('HairStyles', HairStyles.values, HairStyles.ShortWaved),
  hairColor('HairColor', HairColors.values, HairColors.Black),
  hairEffect('HairEffect', HairEffect.values, HairEffect.Solid),
  hairAccent('HairAccent', HairColors.values, HairColors.BlondeGolden),
  headwear('Headwear', Headwear.values, Headwear.Nothing),
  headwearColor('HeadwearColor', [
    ColorLink.MatchHair,
    ...OutfitColors.values,
  ], OutfitColors.Blue),
  facialHair('FacialHair', FacialHairTypes.values, FacialHairTypes.Nothing),
  facialHairColor('FacialHairColor', [
    ColorLink.MatchHair,
    ...HairColors.values,
  ], ColorLink.MatchHair),
  outfit('OutfitTypes', OutfitTypes.values, OutfitTypes.Hoodie),
  outfitColor('OutfitColor', OutfitColors.values, OutfitColors.PastelBlue),
  earrings('Earrings', Earrings.values, Earrings.Nothing),
  piercing('Piercing', Piercing.values, Piercing.Nothing),
  accessories('Accessories', Accessories.values, Accessories.Nothing);

  const AvatarPart(this.prefix, this.choices, this.initial);
  final String prefix;
  final List<Enum> choices;
  final Enum initial;

  String id(Enum choice) => '$prefix/${choice.name}';
}

typedef AvatarOptions = Map<AvatarPart, Enum>;

/// Read only known layer IDs. Never splice markup from a saved SVG into a preview.
AvatarOptions readAvatarOptions(String? svg) {
  final ids = {
    for (final match in RegExp('id="([^"]+)"').allMatches(svg ?? ''))
      match[1]!.trim(),
  };
  // Older exports used different IDs for these choices and omitted bald hair.
  if (ids.contains('SkinColor/Pale')) ids.add('SkinColor/Peach');
  if (ids.contains('Accessories/Kurts')) ids.add('Accessories/Kurt');
  if (ids.contains('Mouth/Scream-Open')) ids.add('Mouth/ScreamOpen');
  if (ids.contains('Nose/Freckles')) ids.add('SkinDetail/Freckles');
  // Headwear was originally stored instead of a haircut.
  for (final hat in Headwear.values) {
    if (ids.contains('HairStyles/${hat.name}')) {
      ids
        ..add('Headwear/${hat.name}')
        ..add('HairStyles/Bald');
      if (hat != Headwear.Eyepatch) ids.add('HeadwearColor/MatchHair');
    }
  }
  final legacy = ids.contains('AvatarMaker');
  return {
    for (final part in AvatarPart.values)
      part:
          part.choices
              .where((choice) => ids.contains(part.id(choice)))
              .firstOrNull ??
          (legacy && part == AvatarPart.hair ? HairStyles.Bald : part.initial),
  };
}

import 'avatar_options.dart';

part 'details.dart';
part 'face.dart';
part 'hair.dart';
part 'outfits.dart';

const _ink = '#282132';
const _shadow = '#4B1D36';
const _white = '#FFFAF4';

String _path(String d, String color, [double opacity = 1]) =>
    '<path d="$d" fill="$color" opacity="$opacity"/>';

String _line(String d, String color, num width, [double opacity = 1]) =>
    '<path d="$d" fill="none" stroke="$color" stroke-width="$width" opacity="$opacity"/>';

String _oval(
  num x,
  num y,
  num rx,
  num ry,
  String color, [
  double opacity = 1,
]) =>
    '<ellipse cx="$x" cy="$y" rx="$rx" ry="$ry" fill="$color" opacity="$opacity"/>';

String _mirror(String svg) =>
    '<g transform="translate(264 0) scale(-1 1)">$svg</g>';
String _pair(String svg) => svg + _mirror(svg);

String _svg(String content, {String viewBox = '0 0 264 280'}) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="264" height="280" '
    'viewBox="$viewBox" stroke-linecap="round" stroke-linejoin="round">'
    '$content</svg>';

String _neck(String skin) =>
    _path('M108 182H156V203L188 219L167 254H97L76 219L108 203Z', skin);

/// The optional colors stay linked until a specific swatch is chosen.
String _color(AvatarOptions options, AvatarPart part) =>
    switch (options[part] ?? part.initial) {
      ColorLink.MatchHair => _color(options, AvatarPart.hairColor),
      HairColors(:final hex) ||
      SkinColors(:final hex) ||
      OutfitColors(:final hex) => hex,
      _ => throw ArgumentError.value(part),
    };

/// Self-contained paths work in both flutter_svg and the Rust avatar rasterizer.
/// Store every selection, even if a hat or closed eyes currently hide it.
String avatarSvg(AvatarOptions options) {
  Enum choice(AvatarPart part) => options[part] ?? part.initial;
  final ids = AvatarPart.values
      .map((part) => '<g id="${part.id(choice(part))}"/>')
      .join();
  final hat = choice(AvatarPart.headwear) as Headwear;
  final hair = _styledHair(
    choice(AvatarPart.hair) as HairStyles,
    choice(AvatarPart.hairColor) as HairColors,
    choice(AvatarPart.hairEffect) as HairEffect,
    choice(AvatarPart.hairAccent) as HairColors,
    hat,
  );
  final (wrap, brim) = _headwear(
    hat,
    _color(options, AvatarPart.headwearColor),
  );
  final jaw = _jaw(choice(AvatarPart.shape) as FaceShape);
  final mouth = choice(AvatarPart.mouth) as Mouths;
  return _svg('''
<defs>$ids${hair.defs}</defs>
${hair.back}$wrap
${_body(_color(options, AvatarPart.skin), jaw)}
${_outfit(choice(AvatarPart.outfit) as OutfitTypes, _color(options, AvatarPart.outfitColor))}
${_skinDetail(choice(AvatarPart.skinDetail) as SkinDetail)}
${_beard(choice(AvatarPart.facialHair) as FacialHairTypes, _color(options, AvatarPart.facialHairColor), jaw)}
${_brows(choice(AvatarPart.eyebrows) as Eyebrows, _color(options, AvatarPart.browColor))}
${_eyeMakeup(choice(AvatarPart.eyeMakeup) as EyeMakeup)}
${_eyes(choice(AvatarPart.eyes) as Eyes, choice(AvatarPart.eyeColor) as EyeColor)}
${_nose(choice(AvatarPart.nose) as Noses)}
${_lipstick(choice(AvatarPart.lipstick) as Lipstick, mouth)}
${_mouth(mouth)}
${_glasses(choice(AvatarPart.accessories) as Accessories)}
${_piercing(choice(AvatarPart.piercing) as Piercing)}
${hair.front}$brim
${hat == Headwear.Hijab ? '' : _earrings(choice(AvatarPart.earrings) as Earrings)}
''');
}

/// Isolate the edited feature so other accessories can't obscure a choice.
String avatarThumbnail(AvatarOptions options, AvatarPart part, Enum choice) {
  final skin = _color(options, AvatarPart.skin);
  String detail(String feature, int y, int radius, {int x = 132}) => _svg(
    _oval(x, y, radius, radius, skin) + feature,
    viewBox: '${x - radius} ${y - radius} ${2 * radius} ${2 * radius}',
  );
  final mouth = options[AvatarPart.mouth]! as Mouths;
  final eyes = options[AvatarPart.eyeColor]! as EyeColor;
  return switch (choice) {
    Eyes() => detail(_eyes(choice, eyes), 124, 54),
    EyeMakeup() => detail(
      _eyeMakeup(choice) + _eyes(Eyes.Default, eyes),
      122,
      55,
    ),
    Eyebrows() => detail(
      _brows(choice, _color(options, AvatarPart.browColor)),
      101,
      56,
    ),
    Mouths() => detail(_mouth(choice), 169, 37),
    Lipstick() => detail(_lipstick(choice, mouth) + _mouth(mouth), 169, 37),
    Noses() => detail(_nose(choice), 142, 48),
    SkinDetail() => detail(_skinDetail(choice) + _nose(Noses.Default), 143, 58),
    Earrings() => _svg(
      _oval(66, 133, 16, 20, skin) +
          _line('M58 131Q62 122 70 136', _shadow, 4, .32) +
          _earrings(choice),
      viewBox: '24 110 74 74',
    ),
    Piercing.Eyebrow => detail(
      _brows(Eyebrows.Default, _ink) + _piercing(Piercing.Eyebrow),
      101,
      27,
      x: 161,
    ),
    Piercing() => detail(_nose(Noses.Default) + _piercing(choice), 145, 25),
    FaceShape() => _svg(
      _body(skin, _jaw(choice)) +
          _eyes(Eyes.Default, eyes) +
          _mouth(Mouths.Default),
      viewBox: '36 25 192 192',
    ),
    OutfitTypes() => _svg(
      _neck(skin) + _outfit(choice, _color(options, AvatarPart.outfitColor)),
      viewBox: '20 128 224 224',
    ),
    _ => avatarSvg({
      ...options,
      if (choice is HairStyles || choice is HairEffect)
        AvatarPart.headwear: Headwear.Nothing,
      if (choice is HairEffect && options[AvatarPart.hair] == HairStyles.Bald)
        AvatarPart.hair: HairStyles.ShortWaved,
      if (choice is Accessories &&
          options[AvatarPart.headwear] == Headwear.Eyepatch)
        AvatarPart.headwear: Headwear.Nothing,
      part: choice,
    }),
  };
}

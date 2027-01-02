part of 'avatar_svg.dart';

/// The temples stay fixed so every hairstyle, frame and earring still fits.
/// The jaw runs from the right ear to the left ear.
String _jaw(FaceShape shape) => switch (shape) {
  FaceShape.Oval => 'C198 173 167 201 132 201S66 173 66 130',
  FaceShape.Round => 'C212 215 52 215 66 130',
  FaceShape.Square =>
    'L196 163Q194 188 164 198Q132 205 100 198Q70 188 68 163L66 130',
  FaceShape.Narrow => 'Q191 169 152 199Q132 214 112 199Q73 169 66 130',
};

String _body(String skin, String jaw) =>
    '''
${_neck(skin)}
${_path('M108 184H156V203Q135 218 108 208Z', _shadow, .22)}
${_pair(_oval(66, 133, 16, 20, skin) + _line('M58 131Q62 122 70 136', _shadow, 4, .32))}
${_path('M66 130L65 104C65 61 91 38 132 38S199 61 199 104L198 130$jaw', skin)}
${_path('M66 130L65 104C65 61 91 38 132 38Q69 61 78 145Q82 159 88 168Q70 152 66 130', _shadow, .08)}
''';

String _skinDetail(SkinDetail style) => switch (style) {
  SkinDetail.Nothing => '',
  SkinDetail.Blush => _pair(_oval(89, 145, 12, 6, '#FA6067', .38)),
  SkinDetail.Freckles => _pair(
    _oval(90, 140, 2, 2, _shadow, .72) +
        _oval(98, 146, 2.4, 2.4, _shadow, .68) +
        _oval(105, 139, 1.9, 1.9, _shadow, .8) +
        _oval(112, 144, 1.5, 1.5, _shadow, .72),
  ),
  SkinDetail.BeautyMark => _oval(164, 150, 3.2, 3.2, _ink),
  SkinDetail.Scar =>
    _line('M173 138L158 159', _shadow, 4, .48) +
        _line(
          'M176 138L161 159M166 142L174 148M160 150L168 156',
          _white,
          2,
          .56,
        ),
};

String _eyeMakeup(EyeMakeup style) => _pair(
  (style == EyeMakeup.Eyeshadow || style == EyeMakeup.Both
          ? _path(
              'M83 115Q100 102 117 115L115 127Q98 116 83 115',
              '#9A4687',
              .64,
            )
          : '') +
      (style == EyeMakeup.Eyeliner || style == EyeMakeup.Both
          ? _path('M82 111L93 115Q105 107 115 119Q104 114 94 121Z', _ink)
          : ''),
);

String _lipstick(Lipstick style, Mouths expression) {
  if (style == Lipstick.Nothing) return '';
  final lips = switch (expression) {
    Mouths.Smile || Mouths.Grimace =>
      'M105 157Q121 151 132 156Q143 151 159 157Q154 185 132 185Q110 185 105 157',
    Mouths.Sad => 'M113 176Q118 154 132 158Q146 154 151 176Q132 170 113 176',
    Mouths.ScreamOpen =>
      'M115 169C115 141 149 141 149 169C149 198 115 198 115 169',
    _ => 'M110 162Q124 154 132 159Q141 154 154 162Q146 177 132 177T110 162',
  };
  return _path(lips, style.hex);
}

String _gold(String d, double weight) =>
    _line(d, '#824426', weight + 2, .85) + _line(d, '#FFD569', weight);

String _earrings(Earrings style) {
  if (style == Earrings.Nothing) return '';
  final stud =
      _oval(62, 148, 5.5, 5.5, '#824426') +
      _oval(62, 148, 4.4, 4.4, '#FFD569') +
      _oval(61, 147, 1.9, 1.9, _white);
  return _pair(switch (style) {
    Earrings.Studs => stud,
    Earrings.Hoops => _gold(
      'M62 146C46 147 46 171 58 171C68 171 70 158 66 154',
      4,
    ),
    Earrings.Dangling =>
      _gold('M62 149V162', 2.5) +
          stud +
          _path('M62 159L70 170L62 181L54 170Z', '#FFB73D') +
          _path('M62 159L62 175L54 170Z', '#FFF1A4'),
    Earrings.Nothing => '',
  });
}

String _piercing(Piercing style) => switch (style) {
  Piercing.Nothing => '',
  Piercing.NoseRing => _gold(
    'M141 141C152 141 148 155 140 151Q136 149 138 146',
    3,
  ),
  Piercing.Septum => _gold('M126 145C120 158 144 158 138 145', 3),
  Piercing.Eyebrow =>
    _gold('M168 94L163 106', 3) +
        _oval(168, 94, 3, 3, '#FFDC78') +
        _oval(163, 106, 3, 3, '#FFDC78'),
};

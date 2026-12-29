part of 'avatar_svg.dart';

/// Back hair goes behind the ears and shoulders. The fringe is drawn last.
(String, String) _hair(HairStyles style, String color) {
  String shape(String d) => _path(d, color);
  String shine(String d) => _line(d, _white, 5, .15);
  String strand(String d) => _line(d, _ink, 6, .22);
  late final long = shape(
    'M48 211L54 89Q56 24 132 24Q208 24 210 89L216 211Q132 234 48 211',
  );
  late final parted =
      shape(
        'M63 122C45 71 79 16 132 28C186 16 217 65 201 122Q192 92 167 84Q140 73 132 53C112 95 83 69 63 122',
      ) +
      shine('M84 67Q95 48 115 45');
  late final wave =
      shape(
        'M64 121C48 92 53 60 74 52C83 26 111 19 139 24Q166 29 183 15Q189 29 182 41C210 49 218 87 199 120L186 88Q180 80 175 66C149 95 111 91 93 80Q74 91 64 121',
      ) +
      shape('M83 69Q103 92 129 93Q110 77 118 68') +
      shine('M83 57Q97 37 127 41M138 42L146 42') +
      strand('M141 75Q165 72 176 53');
  late final crop = shape(
    'M65 122Q51 89 65 62Q78 25 132 25Q186 25 199 62Q213 89 199 122L185 86Q132 74 79 86Z',
  );
  late final bangs =
      shape(
        'M57 124Q43 23 132 23Q221 23 207 124L192 83L150 86L144 70L142 86L73 84Z',
      ) +
      shine('M81 63Q92 45 110 42');
  late final curls =
      shape(
        'M64 119Q40 108 52 85Q36 58 66 49Q60 23 92 26Q107 4 131 20Q156 3 174 25Q205 17 203 48Q228 58 212 82Q226 107 200 119L190 90Q175 94 166 75Q152 96 132 80Q107 100 94 77Q91 91 73 91Z',
      ) +
      shine('M74 54Q76 39 92 43M105 35Q115 26 127 34');
  late final fro = shape(
    'M67 154Q24 165 26 128Q0 112 22 85Q9 55 42 46Q44 15 79 24Q93 2 117 15Q138 0 157 16Q191 4 200 32Q234 25 231 63Q259 78 240 102Q257 137 222 141Q209 164 190 153Z',
  );
  late final bun =
      _oval(134, 40, 44, 37, color) + shine('M104 30Q111 16 129 14');
  late final sides = _pair(
    shape('M64 95Q50 125 61 174T54 230Q98 218 80 158Q70 129 78 85Z') +
        shine('M66 159Q76 188 68 202'),
  );
  late final links = _pair(
    _line('M65 90Q57 142 62 173T53 225', color, 22) +
        _line('M52 112Q33 154 42 198', color, 18) +
        strand('M55 115Q44 151 52 179'),
  );
  late final locks = _pair(
    _line('M120 32Q78 30 63 98M106 52L84 86M121 54L115 75', color, 21) +
        strand('M99 48Q83 60 77 80M117 51L108 75'),
  );
  return switch (style) {
    HairStyles.Bald => ('', ''),
    HairStyles.Long => (long, parted + sides),
    HairStyles.BobCut => (
      shape('M43 163Q27 18 132 18Q237 18 221 163Q132 191 43 163'),
      parted + _pair(shape('M59 83L52 160L80 168Q67 124 79 80Z')),
    ),
    HairStyles.Bun => (bun, parted + strand('M163 42Q181 49 188 64')),
    HairStyles.LongCurly => (
      fro +
          _pair(
            shape('M37 118Q12 145 34 162Q11 193 40 206Q31 235 85 221L105 139Z'),
          ),
      curls + sides,
    ),
    HairStyles.LongCurvy => (
      shape(
        'M49 103C42 37 86 13 136 29C204 4 229 73 214 126C192 180 260 195 210 227L64 232C-1 214 61 165 49 103',
      ),
      wave + sides,
    ),
    HairStyles.LongDreads => (long, links + crop + locks),
    HairStyles.Frida => (bun, parted + _flowers()),
    HairStyles.Fro => (fro, curls),
    HairStyles.FroWithBand => (
      fro,
      curls + _line('M55 88C68 16 196 16 209 88', '#F9AB69', 13),
    ),
    HairStyles.MiaWallace => (
      shape('M45 195Q35 18 132 18Q229 18 219 195Z'),
      bangs + _pair(shape('M54 76L47 194L84 188Q64 151 76 72Z')),
    ),
    HairStyles.ItsNotShort => (
      _pair(_oval(66, 111, 30, 63, color)),
      wave + _pair(shape('M60 75Q40 105 53 163Q77 145 76 79Z')),
    ),
    HairStyles.LongShavedSides => (
      shape('M126 30Q220 21 213 121L229 233L155 209Z'),
      shape(
            'M64 114C53 68 81 20 122 22C211 7 211 88 209 126L216 229C170 200 216 135 155 94Q132 81 129 54Q78 57 64 114',
          ) +
          shine('M144 40Q174 42 190 73'),
    ),
    HairStyles.LongStraight => (long, parted),
    HairStyles.LongStraight2 => (long, bangs),
    HairStyles.LongStraightStrand => (
      long,
      parted + shape('M132 45Q127 104 77 112Q103 91 97 70Z'),
    ),
    HairStyles.ShortDreads => ('', crop + locks),
    HairStyles.ShortDreads2 => (
      '',
      curls + locks + _line('M127 38L99 89M161 44L148 81', color, 17),
    ),
    HairStyles.ShortFrizzle => (
      '',
      shape(
            'M65 115L48 91L57 73L40 58L74 57L66 25L104 37L119 9L138 29L167 8L171 35L208 26L199 56L226 67L199 114L180 78L157 88L132 71L112 91L83 75Z',
          ) +
          shine('M86 56L108 51L118 42'),
    ),
    HairStyles.ShortShaggy => (
      '',
      wave + shape('M91 59Q101 87 76 103Q110 96 117 74L148 87L169 96L159 64Z'),
    ),
    HairStyles.ShortCurly => ('', curls),
    HairStyles.ShortFlat => (
      '',
      shape('M65 117L54 51Q51 27 76 27H188Q213 27 210 51L199 117L185 76H79Z') +
          shine('M79 43H125'),
    ),
    HairStyles.ShortRound => ('', crop + shine('M85 58Q101 39 131 40')),
    HairStyles.ShortWaved => ('', wave),
    HairStyles.ShortSides => (
      '',
      _pair(shape('M65 118Q53 69 82 57Q88 83 75 94Z')),
    ),
    HairStyles.ShortCaesar => (
      '',
      crop + shape('M74 68H190V91H74Z') + shine('M88 61Q97 50 111 49'),
    ),
    HairStyles.ShortCaesarSides => (
      '',
      crop +
          _line('M161 54L193 71', _white, 5, .67) +
          shape('M79 81L104 94L137 72Z'),
    ),
  };
}

String _flowers() {
  final petals = StringBuffer();
  for (final (x, y) in [(76, 64), (101, 45), (132, 39), (163, 45), (188, 64)]) {
    final color = x.isEven ? '#F55772' : '#FFC862';
    petals.write(_oval(x, y, 16, 14, color) + _oval(x, y, 6, 6, _white));
  }
  return petals.toString();
}

(String, String) _headwear(Headwear style, String color) {
  String shape(String d) => _path(d, color);
  String shine(String d) => _line(d, _white, 5, .23);
  String strand(String d) => _line(d, _ink, 6, .22);
  return switch (style) {
    Headwear.Nothing => ('', ''),
    Headwear.BaseballCap => (
      '',
      shape('M52 87Q49 21 132 18Q215 21 212 87Z') +
          _oval(132, 18, 10, 5, color) +
          strand('M131 22Q99 36 102 73') +
          _path(
            'M52 83Q117 66 212 81Q241 86 244 94Q237 102 173 93L52 90Z',
            color,
          ) +
          _path(
            'M52 83Q117 66 212 81Q241 86 244 94Q237 102 173 93L52 90Z',
            _ink,
            .24,
          ) +
          _path(
            'M151 36L156 48L169 53L156 58L151 70L146 58L133 53L146 48Z',
            _white,
          ),
    ),
    Headwear.BucketHat => (
      '',
      shape('M52 80L64 36Q66 24 83 22Q132 14 181 22Q198 24 200 36L212 80Z') +
          strand('M59 60Q132 48 205 60') +
          shape('M51 69Q132 56 213 69L235 101Q202 89 132 89Q62 89 29 101Z') +
          _path(
            'M51 69Q132 56 213 69L235 101Q202 89 132 89Q62 89 29 101Z',
            _ink,
            .12,
          ) +
          _line('M47 88Q132 68 217 88', _white, 3, .6),
    ),
    Headwear.Eyepatch => (
      '',
      _line('M68 97L185 146', _ink, 6) +
          _path('M80 106L124 114Q127 145 100 143Q80 139 80 106', _ink),
    ),
    Headwear.Hat => (
      '',
      shape('M65 77L78 25Q80 18 98 21Q132 28 166 21Q184 18 186 25L199 77Z') +
          _path('M69 62H195L201 78H63Z', '#ED9363') +
          _oval(132, 79, 107, 10, color) +
          _oval(132, 80, 107, 8, _ink, .14),
    ),
    Headwear.Hijab => (
      shape('M46 202L55 91H209L218 202Z'),
      shape(
            'M35 222Q53 178 47 108Q44 17 132 17Q220 17 217 108Q211 178 229 222L132 251Z M132 48C113 82 66 76 72 134C75 172 104 199 132 199S189 172 192 134C198 76 151 82 132 48Z',
          ) +
          strand('M62 149Q74 201 158 224') +
          shine('M77 67Q90 41 116 38'),
    ),
    Headwear.Turban => (
      '',
      shape(
            'M64 109C31 51 84 12 132 19C180 12 233 51 200 109Q162 91 132 77Q102 91 64 109',
          ) +
          shine('M79 86Q131 68 167 34') +
          strand('M103 32L184 85') +
          _oval(132, 67, 13, 16, '#EFB259'),
    ),
    Headwear.WinterHat1 ||
    Headwear.WinterHat2 ||
    Headwear.WinterHat3 ||
    Headwear.WinterHat4 => ('', _beanie(style, color)),
  };
}

String _beanie(Headwear style, String color) {
  final pom = style == Headwear.WinterHat2 || style == Headwear.WinterHat4;
  final striped = style == Headwear.WinterHat3 || style == Headwear.WinterHat4;
  return '''
${pom ? _oval(132, 20, 19, 19, _white) : ''}
${_path('M53 94Q52 22 132 22Q212 22 211 94Z', color)}
${striped ? _line('M69 59Q132 35 195 59', _white, 9, .84) : ''}
${_path('M47 80Q132 57 217 80V105Q132 82 47 105Z', color)}
${_path('M47 80Q132 57 217 80V105Q132 82 47 105Z', _white, .24)}
${_line('M66 86V95M76 84V93M86 82V91', _ink, 4, .28)}
''';
}

/// Tint just the hair, keeping highlights aligned across mirrored locks.
({String defs, String back, String front}) _styledHair(
  HairStyles style,
  HairColors base,
  HairEffect effect,
  HairColors accent,
  Headwear hat,
) {
  if (style == HairStyles.Bald ||
      hat == Headwear.Hijab ||
      hat == Headwear.Turban) {
    return (defs: '', back: '', front: '');
  }
  var defs = '';
  var color = base.hex;
  if (effect == HairEffect.Ombre) {
    final long = switch (style) {
      HairStyles.Long ||
      HairStyles.LongCurly ||
      HairStyles.LongCurvy ||
      HairStyles.LongStraight ||
      HairStyles.LongStraight2 ||
      HairStyles.LongStraightStrand ||
      HairStyles.LongShavedSides ||
      HairStyles.LongDreads ||
      HairStyles.MiaWallace => true,
      _ => false,
    };
    defs =
        '<linearGradient id="ombre" gradientUnits="userSpaceOnUse" x1="0" x2="0" y1="30" y2="${long ? 200 : 96}"> '
        '<stop offset="0" stop-color="${base.hex}"/><stop offset="1" stop-color="${accent.hex}"/></linearGradient>';
    color = 'url(#ombre)';
  }
  var (back, front) = _hair(style, color);
  if (effect == HairEffect.Split || effect == HairEffect.Highlights) {
    final mask = effect == HairEffect.Split
        ? 'M132 0H264V280H132Z'
        : 'M96 0Q41 68 64 237L77 237Q51 72 115 0Z M141 0Q121 51 84 96L99 97Q133 58 148 0Z M176 0Q220 66 201 237H187Q206 61 164 0Z';
    defs += '<clipPath id="accent"><path d="$mask"/></clipPath>';
    final (tintedBack, tintedFront) = _hair(style, accent.hex);
    back += _clip('accent', tintedBack);
    front += _clip('accent', tintedFront);
  }
  if (hat != Headwear.Nothing && hat != Headwear.Eyepatch) {
    // Hide the crown under the hat while retaining the fringe and side locks.
    defs +=
        '<clipPath id="brim"><path d="M56 77Q132 63 208 77L264 125V280H0V125Z"/></clipPath>';
    back = _clip('brim', back);
    front = _clip('brim', front);
  }
  return (defs: defs, back: back, front: front);
}

String _clip(String id, String content) =>
    content.isEmpty ? '' : '<g clip-path="url(#$id)">$content</g>';

part of 'avatar_svg.dart';

String _eyes(Eyes style, EyeColor color) {
  String pupil(num x, num y) =>
      _oval(x, y, 8.5, 11.5, _ink) +
      _oval(x, y, 6.7, 9.5, color.hex) +
      _oval(x, y, 3.5, 5.2, _ink) +
      _oval(x - 2.5, y - 4, 2.4, 2.4, _white);
  final open = pupil(103, 124);
  final happy = _line('M92 126Q102 111 113 126', _ink, 5.5);
  final wink = _line('M93 119L109 124L94 129', _ink, 5);
  final wide = _oval(103, 123, 15, 16, _white) + pupil(103, 123);
  return switch (style) {
    Eyes.Default => _pair(open),
    Eyes.Happy => _pair(happy),
    Eyes.Wink => wink + _mirror(open),
    Eyes.WinkWacky => wink + _mirror(wide),
    Eyes.Closed => _pair(_line('M92 122Q103 134 114 122', _ink, 5)),
    Eyes.Surprised => _pair(wide),
    Eyes.Side => pupil(98, 124) + pupil(156, 124),
    Eyes.Squint => _pair(_line('M92 125Q102 121 113 125', _ink, 5)),
    Eyes.Dizzy => _pair(_line('M95 116L111 132M111 116L95 132', _ink, 5)),
    Eyes.Hearts => _pair(
      _path(
        'M103 139L90 126C80 113 97 105 103 116C110 105 126 113 116 126Z',
        '#E73358',
      ),
    ),
    Eyes.EyeRoll => _pair(
      _oval(103, 124, 14, 15, _white) +
          _oval(104, 117, 7, 8, color.hex) +
          _oval(104, 117, 3, 4, _ink),
    ),
    Eyes.Cry =>
      _pair(_line('M92 126Q102 133 113 123', _ink, 5)) +
          _path('M94 133Q82 151 94 151Q106 151 94 133', '#67C9F1'),
  };
}

String _brows(Eyebrows style, String color) {
  const relaxed = 'M90 103Q101 96 113 101';
  const raised = 'M88 101Q98 88 113 95';
  const low = 'M91 102L114 107';
  const worried = 'M90 105Q107 104 113 95';
  final (left, right, width) = switch (style) {
    Eyebrows.Default => (relaxed, relaxed, 5),
    Eyebrows.DefaultNatural => (relaxed, relaxed, 8),
    Eyebrows.Angry => (low, low, 6),
    Eyebrows.AngryNatural => (
      'M90 97Q105 98 115 108',
      'M90 97Q105 98 115 108',
      8,
    ),
    Eyebrows.FlatNatural => ('M90 101H113', 'M90 101H113', 7),
    Eyebrows.FrownNatural => (
      'M89 99Q104 106 118 105',
      'M89 99Q104 106 118 105',
      7,
    ),
    Eyebrows.RaisedExcited => (raised, raised, 4),
    Eyebrows.RaisedExcitedNatural => (raised, raised, 7),
    Eyebrows.SadConcerned => (worried, worried, 4),
    Eyebrows.SadConcernedNatural => (worried, worried, 7),
    Eyebrows.UnibrowNatural => (
      'M87 102Q103 95 132 103',
      'M87 102Q103 95 132 103',
      7,
    ),
    Eyebrows.UpDown => (raised, low, 5),
    Eyebrows.UpDownNatural => (raised, low, 8),
  };
  return _line(left, color, width) + _mirror(_line(right, color, width));
}

String _nose(Noses style) {
  final curve = _line('M125 144Q132 149 139 144', _shadow, 4, .48);
  return switch (style) {
    Noses.Default => curve,
    Noses.Button =>
      _oval(132, 142, 8, 5, _shadow, .26) +
          _oval(130, 140, 3, 1.5, _white, .45),
    Noses.Angular => _line('M132 130L125 144L135 146', _shadow, 4, .50),
  };
}

String _mouth(Mouths style) {
  const tongue = '#FF798D';
  late final grin =
      _path(
        'M113 159Q132 162 151 159C155 159 154 164 152 168C144 186 120 186 112 168Q108 159 113 159',
        _ink,
      ) +
      _path('M116 162Q132 164 148 162L145 168Q132 171 119 168Z', _white) +
      _path('M123 178Q133 170 142 178Q133 183 123 178', tongue);
  return switch (style) {
    Mouths.Smile => grin,
    Mouths.Default => _line('M118 163Q132 177 146 163', _ink, 5),
    Mouths.Twinkle => _line('M120 166Q136 173 148 160', _ink, 5),
    Mouths.Concerned => _line('M119 170Q125 163 132 168T145 166', _ink, 5),
    Mouths.Disbelief => _line('M119 169L145 164', _ink, 5),
    Mouths.Eating =>
      _line('M120 162Q133 174 145 162', _ink, 5) +
          _path('M135 165Q148 146 151 158Q151 166 135 165', tongue),
    Mouths.Grimace =>
      _path('M113 160H151Q158 166 151 174H113Q106 166 113 160', _ink) +
          _line('M116 167H148', _white, 7) +
          _line('M113 167H151', _ink, 1),
    Mouths.ScreamOpen =>
      _oval(132, 170, 13, 16, _ink) + _oval(132, 178, 9, 5, tongue),
    Mouths.Sad => _line('M118 171Q132 157 146 171', _ink, 5),
    Mouths.Serious => _line('M119 166H145', _ink, 5),
    Mouths.Tongue =>
      _line('M115 162Q132 174 149 162', _ink, 5) +
          _path(
            'M123 167Q132 169 141 167V175C141 188 123 188 123 175Z',
            tongue,
          ) +
          _line('M132 169V175', _shadow, 2, .4),
    Mouths.Vomit =>
      _oval(132, 169, 17, 10, _ink) +
          _path(
            'M120 169Q132 165 144 169L148 193Q146 201 138 194L136 201Q131 208 127 200L125 186Q115 195 117 181Z',
            '#8CC853',
          ),
  };
}

String _beard(
  FacialHairTypes style,
  String color,
  String jaw,
) => switch (style) {
  FacialHairTypes.Nothing => '',
  FacialHairTypes.Stubble =>
    _path('M66 130Q89 190 132 183Q175 190 198 130$jaw', color, .22) +
        _pair(
          [
            for (final (x, y) in [
              (81, 157),
              (85, 165),
              (90, 160),
              (91, 172),
              (96, 167),
              (99, 179),
              (103, 173),
              (108, 182),
              (112, 188),
              (117, 183),
              (122, 190),
              (127, 188),
            ])
              _oval(x, y, 1.35, 1.7, color, .82),
          ].join(),
        ),
  FacialHairTypes.Goatee => _path(
    'M110 158Q132 146 154 158C168 180 153 212 132 212S96 180 110 158 M113 162C105 184 127 195 132 195S159 184 151 162Q132 156 113 162Z',
    color,
  ),
  FacialHairTypes.ChinBeard =>
    _path('M108 183Q132 196 156 183Q157 204 132 215Q107 204 108 183', color) +
        _line('M121 195Q123 201 127 202', _white, 3, .18),
  FacialHairTypes.FullBeard =>
    _path(
          'M66 122C77 145 83 165 102 168C107 146 157 146 162 168C181 165 187 145 198 122L197 151C195 190 164 218 132 218S69 190 67 151Z',
          color,
        ) +
        _oval(132, 169, 24, 15, '#ED956B', .28) +
        _path('M77 172Q132 229 187 172Q133 248 77 172', _shadow, .23),
  FacialHairTypes.BeardLight => _path(
    'M66 130Q75 158 104 173Q132 202 160 173Q189 158 198 130$jaw',
    color,
    .72,
  ),
  FacialHairTypes.MoustacheFancy => _pair(
    _path('M132 154C120 143 104 170 94 152C96 177 128 165 132 154', color),
  ),
  FacialHairTypes.MoustacheMagnum => _pair(
    _path('M132 153Q113 144 104 168L132 157Z', color),
  ),
};

String _glasses(Accessories style) {
  final (lens, frame, width, tinted) = switch (style) {
    Accessories.Kurt => (
      'M80 119C84 94 134 107 122 131C114 150 74 144 80 119Z',
      _white,
      7,
      true,
    ),
    Accessories.Glasses => (
      'M80 110Q100 106 123 111L121 130Q118 143 99 141Q83 141 82 128Z',
      _ink,
      5,
      false,
    ),
    Accessories.PrescriptionGlasses => (
      'M78 114Q99 103 123 113Q125 142 102 142Q80 142 78 114Z',
      '#874335',
      5,
      false,
    ),
    Accessories.Round => (
      'M122 124A20 20 0 1 1 82 124A20 20 0 1 1 122 124Z',
      _ink,
      4,
      false,
    ),
    Accessories.Sunglasses => (
      'M79 115Q93 105 122 111L121 126Q118 147 99 142Q77 137 79 115Z',
      _ink,
      5,
      true,
    ),
    Accessories.Wayfarers => (
      'M77 109L124 110L120 133Q117 143 92 139Q81 137 77 109Z',
      '#43344C',
      6,
      true,
    ),
    Accessories.Nothing => ('', '', 0, false),
  };
  if (lens.isEmpty) return '';
  return _line(
        'M122 120Q132 115 142 120M66 118L80 117M198 118L184 117',
        frame,
        width,
      ) +
      _pair(
        _path(lens, tinted ? '#303047' : _white, tinted ? 1 : .16) +
            _line(lens, frame, width) +
            _line('M89 122L96 115M91 130L104 117', _white, 3, .36),
      );
}

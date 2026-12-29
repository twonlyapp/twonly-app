part of 'avatar_svg.dart';

String _outfit(OutfitTypes style, String color) {
  // All necklines share the same shoulder and sleeve silhouette.
  final neckline = switch (style) {
    OutfitTypes.ShirtScoopNeck => 'L92 210Q132 272 172 210',
    OutfitTypes.ShirtVNeck => 'L106 204L132 232L158 204',
    _ => 'L106 204C111 229 153 229 158 204',
  };
  final shirt = _path(
    'M28 280Q31 228 78 215$neckline L186 215Q233 228 236 280Z',
    color,
  );
  final seam = _pair(_path('M56 280L67 247L68 280Z', _ink, .14));
  final collar = _line('M162 206C155 236 109 236 102 206', _ink, 6, .16);
  final detail = switch (style) {
    OutfitTypes.Hoodie =>
      _path(
            'M74 225Q60 192 92 194L108 197V205Q132 218 156 205V197L172 194Q204 192 190 225L132 248Z',
            color,
          ) +
          _pair(
            _path('M80 208Q109 210 132 238Q113 222 80 208', _white, .36) +
                _path('M70 213Q82 222 132 244Q85 237 70 213', _ink, .19) +
                _oval(105, 234, 5, 5, _ink, .52) +
                _line('M105 235L102 264', _white, 4),
          ),
    OutfitTypes.ShirtCrewNeck => collar,
    OutfitTypes.ShirtScoopNeck => _line(
      'M92 211Q132 276 172 211',
      _ink,
      5,
      .18,
    ),
    OutfitTypes.ShirtVNeck => _line('M104 207L132 236L160 207', _ink, 6, .18),
    OutfitTypes.GraphicShirt =>
      collar +
          _oval(132, 258, 20, 20, '#FFCE59') +
          _pair(_oval(126, 254, 2.4, 4, _ink)) +
          _line('M123 262Q132 272 141 262', _ink, 3),
    OutfitTypes.CollarSweater =>
      _pair(_path('M106 199L132 221L108 236L92 210Z', _white)) +
          _line('M132 222V259', _ink, 3, .18) +
          _oval(132, 236, 3, 3, _white) +
          _oval(132, 250, 3, 3, _white),
    OutfitTypes.Overall =>
      collar +
          _pair(
            _path('M74 216L90 210L100 242H132V280H72L79 249Z', '#344973') +
                _oval(90, 248, 5, 5, '#FFCF74'),
          ) +
          _line('M107 280V259H157V280', _white, 2, .56),
    OutfitTypes.BlazerSweater || OutfitTypes.BlazerTShirt =>
      (style == OutfitTypes.BlazerSweater
              ? _path('M105 201Q132 212 159 201V229H105Z', color) +
                    _line('M107 208Q132 218 157 208', _ink, 4, .2)
              : collar) +
          _pair(
            _path('M28 280Q31 227 78 215L103 204L120 280Z', _ink) +
                _path('M103 204L78 230L91 236L82 243L120 280Z', '#49465D'),
          ),
  };
  return '$shirt$detail$seam';
}

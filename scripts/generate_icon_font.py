#!/usr/bin/env python3
"""Build the MyIcons font and Dart enum from the SVGs in assets/icons.

Add an icon:
  1. Save a monochrome SVG as assets/icons/<snake_case_name>.svg. Fills, strokes
     and transforms all work. If the icon should flip in right-to-left layouts,
     add data-mirror-rtl="true" to its <svg> element.
  2. Run: python3 scripts/generate_icon_font.py
  3. Use it: MyIcon(MyIcons.<camelCaseName>)
  4. Fully restart the app, since hot reload does not pick up font changes.

test/visual/elements/my_icon_font_test.dart compares every glyph with its SVG.

The first run installs the pinned packages below into .dart_tool. Existing icons
keep their codepoints, which are read back from the generated enum.
"""

import copy
import os
import re
import subprocess
import sys
import venv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VENV = ROOT / ".dart_tool" / "icon_font_venv"
REQUIREMENTS = [
    "fonttools==4.69.1",
    "lxml==6.2.1",
    "picosvg==0.23.0",
    "skia-pathops==0.9.2",
]

try:
    import pathops
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.cu2quPen import Cu2QuPen
    from fontTools.pens.transformPen import TransformPen
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    from picosvg.svg import SVG
    from picosvg.svg_pathops import skia_path, svg_commands
    from picosvg.svg_transform import Affine2D
    from picosvg.svg_types import SVGPath
except ImportError:
    if Path(sys.prefix) == VENV:
        raise
    print("Installing the font tools (first run only)...")
    venv.create(VENV, with_pip=True, clear=True)
    python = VENV / "bin" / "python"
    subprocess.run(
        [python, "-m", "pip", "install", "--quiet", "--disable-pip-version-check"]
        + REQUIREMENTS,
        check=True,
    )
    os.execv(python, [str(python), *sys.argv])

ICONS = ROOT / "assets" / "icons"
FONT = ROOT / "assets" / "fonts" / "MyIcons.ttf"
ENUM = ROOT / "lib" / "src" / "visual" / "elements" / "my_icons.element.dart"
FAMILY = "MyIcons"
UNITS_PER_EM = 4800
# In font units, 200 of which are one SVG unit.
CURVE_TOLERANCE = 0.5
# 2026-01-01 in seconds since 1904, the epoch of font files.
FIXED_DATE = 3850070400
FIRST_CODEPOINT = 0xE000
LAST_CODEPOINT = 0xF8FF
# Multicolored, so they stay vector graphics (see compile_svgs.dart).
EXCLUDED_PREFIX = "verified_badge"
BLACK = {"#000", "#000000", "black", "currentColor"}
LINE_CAPS = {
    "butt": pathops.LineCap.BUTT_CAP,
    "round": pathops.LineCap.ROUND_CAP,
    "square": pathops.LineCap.SQUARE_CAP,
}
LINE_JOINS = {
    "miter": pathops.LineJoin.MITER_JOIN,
    "round": pathops.LineJoin.ROUND_JOIN,
    "bevel": pathops.LineJoin.BEVEL_JOIN,
}
RESERVED = set(
    "assert break case catch class const continue default do else enum extends "
    "false final finally for if in is new null rethrow return super switch this "
    "throw true try var void while with values index name".split()
)


def camel_case(name):
    first, *rest = name.split("_")
    return first + "".join(part[:1].upper() + part[1:] for part in rest)


class IconSVG(SVG):
    """Strokes at font scale. picosvg's own 24 unit scale visibly flattens curves
    and makes Skia drop parts of some icons when it simplifies them."""

    def _stroke(self, shape):
        scale = UNITS_PER_EM / self.view_box().w
        big = copy.deepcopy(shape).as_path()
        big = big.apply_transform(Affine2D(scale, 0, 0, scale, 0, 0))
        big.stroke_width = shape.stroke_width * scale
        path = skia_path(big.as_cmd_seq(), "nonzero")
        if shape.stroke_dasharray != "none":
            raise ValueError("dashed strokes are not supported")
        path.stroke(
            big.stroke_width,
            LINE_CAPS[shape.stroke_linecap],
            LINE_JOINS[shape.stroke_linejoin],
            shape.stroke_miterlimit,
        )
        path.convertConicsToQuads(CURVE_TOLERANCE)
        # Only the outline is replaced, picosvg still sorts out fill and opacity.
        outlines = list(super()._stroke(shape))
        stroked = SVGPath().update_path(svg_commands(path))
        stroked = stroked.apply_transform(Affine2D(1 / scale, 0, 0, 1 / scale, 0, 0))
        outlines[-1].d = stroked.d
        return tuple(outlines)


def outline(source):
    """Returns the icon as one filled outline in font units, y pointing down."""
    svg = IconSVG.fromstring(source)
    # A copy would be a plain SVG, without the stroking above.
    svg.topicosvg(ndigits=6, inplace=True)
    box = svg.view_box()
    if box is None or box.w != box.h:
        raise ValueError("needs a square viewBox")
    scale = UNITS_PER_EM / box.w
    to_font = Affine2D(scale, 0, 0, scale, -box.x * scale, -box.y * scale)
    result = pathops.Path()
    for shape in svg.shapes():
        if shape.fill not in BLACK or shape.opacity != 1 or shape.fill_opacity != 1:
            raise ValueError(
                f"must be opaque black, found fill {shape.fill!r} "
                f"with opacity {shape.opacity * shape.fill_opacity}"
            )
        shape = shape.as_path().apply_transform(to_font)
        path = skia_path(shape.as_cmd_seq(), shape.fill_rule)
        path.convertConicsToQuads(CURVE_TOLERANCE)
        result = pathops.op(result, path, pathops.PathOp.UNION)
    if not list(result.segments):
        raise ValueError("draws nothing")
    left, top, right, bottom = result.bounds
    if min(left, top) < 0 or max(right, bottom) > UNITS_PER_EM:
        # An SVG clips at its view box, a glyph does not.
        clip = pathops.Path()
        pen = clip.getPen()
        pen.moveTo((0, 0))
        pen.lineTo((UNITS_PER_EM, 0))
        pen.lineTo((UNITS_PER_EM, UNITS_PER_EM))
        pen.lineTo((0, UNITS_PER_EM))
        pen.closePath()
        result = pathops.op(result, clip, pathops.PathOp.INTERSECTION)
    return result


def glyph(source):
    pen = TTGlyphPen(None)
    to_quadratic = Cu2QuPen(pen, max_err=CURVE_TOLERANCE)
    # SVG y points down, font y points up.
    outline(source).draw(TransformPen(to_quadratic, (1, 0, 0, -1, 0, UNITS_PER_EM)))
    return pen.glyph()


def assign_codepoints(names):
    known = {}
    if ENUM.exists():
        for name, code in re.findall(
            r"^  (\w+)\(\s*IconData\(\s*0x([0-9a-f]+)", ENUM.read_text(), re.M
        ):
            known[name] = int(code, 16)
    result, used = {}, set()
    for name in names:
        code = known.get(camel_case(name))
        # Two branches can each add an icon with the same codepoint.
        if code is not None and code not in used:
            result[name] = code
            used.add(code)
    following = max([FIRST_CODEPOINT - 1, *known.values()]) + 1
    for name in names:
        if name not in result:
            result[name] = following
            following += 1
    if following - 1 > LAST_CODEPOINT:
        raise SystemExit("Out of private use codepoints.")
    return result


def write_font(glyphs, codepoints):
    order = [".notdef", *glyphs]
    builder = FontBuilder(UNITS_PER_EM, isTTF=True)
    builder.setupGlyphOrder(order)
    builder.setupCharacterMap({codepoints[name]: name for name in glyphs})
    builder.setupGlyf({".notdef": TTGlyphPen(None).glyph(), **glyphs})
    table = builder.font["glyf"]
    builder.setupHorizontalMetrics(
        {name: (UNITS_PER_EM, getattr(table[name], "xMin", 0)) for name in order}
    )
    # The em box is exactly the view box, so Icon centers it without an offset.
    builder.setupHorizontalHeader(ascent=UNITS_PER_EM, descent=0, lineGap=0)
    builder.setupOS2(
        sTypoAscender=UNITS_PER_EM,
        sTypoDescender=0,
        sTypoLineGap=0,
        usWinAscent=UNITS_PER_EM,
        usWinDescent=0,
    )
    # App Store Connect rejects fonts without a full and PostScript name.
    builder.setupNameTable(
        {
            "familyName": FAMILY,
            "styleName": "Regular",
            "uniqueFontIdentifier": f"{FAMILY}-Regular",
            "fullName": f"{FAMILY} Regular",
            "version": "Version 1.000",
            "psName": f"{FAMILY}-Regular",
        }
    )
    builder.setupPost(keepGlyphNames=False)
    # Keeps the output identical when no icon changed.
    builder.updateHead(created=FIXED_DATE, modified=FIXED_DATE)
    builder.font.recalcTimestamp = False
    builder.save(FONT)


def write_enum(names, codepoints, mirrored):
    entries = []
    for name in names:
        mirror = ", matchTextDirection: true" if name in mirrored else ""
        entries.append(
            f"  {camel_case(name)}(IconData({codepoints[name]:#06x}, "
            f"fontFamily: '{FAMILY}'{mirror}))"
        )
    ENUM.write_text(
        "// Generated by scripts/generate_icon_font.py from assets/icons.\n"
        "// Do not edit. The script explains how to add an icon.\n\n"
        "import 'package:flutter/widgets.dart' show IconData;\n\n"
        "enum MyIcons {\n" + ",\n".join(entries) + ";\n\n"
        "  const MyIcons(this.data);\n\n"
        "  final IconData data;\n"
        "}\n"
    )
    subprocess.run(["dart", "format", str(ENUM)], check=True, cwd=ROOT)


def main():
    glyphs, mirrored, errors = {}, set(), []
    for file in sorted(ICONS.glob("*.svg")):
        name = file.stem
        if name.startswith(EXCLUDED_PREFIX):
            continue
        try:
            if not re.fullmatch(r"[a-z][a-z0-9]*(_[a-z0-9]+)*", name):
                raise ValueError("file name must be snake_case")
            if camel_case(name) in RESERVED:
                raise ValueError("file name is a reserved Dart word")
            if any(camel_case(name) == camel_case(other) for other in glyphs):
                raise ValueError("file name gives the same Dart name as another icon")
            source = file.read_text()
            glyphs[name] = glyph(source)
            if re.search(r'<svg[^>]*\sdata-mirror-rtl="true"', source):
                mirrored.add(name)
        except Exception as error:
            errors.append(f"  {file.relative_to(ROOT)}: {error}")
    if errors:
        raise SystemExit("Nothing was written:\n" + "\n".join(errors))

    names = list(glyphs)
    codepoints = assign_codepoints(names)
    write_font(glyphs, codepoints)
    write_enum(names, codepoints, mirrored)
    print(f"{len(names)} icons, {FONT.stat().st_size / 1024:.0f} KB: {FONT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()

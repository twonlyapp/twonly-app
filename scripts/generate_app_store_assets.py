#!/usr/bin/env python3
"""Generate localized App Store artwork and device screenshots using Pillow.

    python3 scripts/generate_app_store_assets.py

Reads the real iPhone captures and captions from the screenshot workflow.
Writes Header, Search, iPhone 6.1/6.3-inch and iPad 12.9/13-inch assets to
docs/screenshots/output/app-store/<language>/. iPad exports use the same iPhone
captures, fitted proportionally onto a larger canvas. All exports are RGB PNGs.
The screenshots follow the Instagram slides (docs/screenshots/compose_instagram.py).
The fonts are bundled with their licenses in docs/screenshots/fixtures/fonts/.
"""

import argparse
import json
from concurrent.futures import ProcessPoolExecutor
from functools import partial
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

from generate_feature_graphics import (
    COLUMN_END,
    COPY,
    CREAM,
    GREEN,
    INK,
    MUTED,
    ROOT,
    font_file,
    is_arabic,
)


DEVICES = {
    "iphone-6.1": (1179, 2556),
    "iphone-6.3": (1206, 2622),
    "ipad-12.9": (2048, 2732),
    "ipad-13": (2064, 2752),
}
CREATIVES = {"header": (3840, 1646), "search": (3840, 2560)}
LOCALES = {copy["language"]: locale for locale, copy in COPY.items()}


def font(size, style="Regular", value=""):
    face = ImageFont.truetype(str(font_file(value)), round(size))
    face.set_variation_by_name(style)
    return face


def load_capture(path):
    """Remove system bars using the metadata recorded with the real capture."""
    meta = json.loads(path.with_suffix(".json").read_text())
    with Image.open(path) as source:
        shot = source.convert("RGB")
    return shot.crop((0, int(meta["top"]), shot.width,
                      shot.height - int(meta["bottom"])))


def rounded(shot, width, height, radius):
    card = shot.resize((width, height), Image.Resampling.LANCZOS).convert("RGBA")
    mask = Image.new("L", card.size)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, width - 1, height - 1), radius=radius, fill=255,
    )
    card.putalpha(mask)
    return card


LIGHT = (132, 222, 181)


def lines_of(draw, value, face, width):
    """Wraps text to the width, keeping the line breaks written in it."""
    lines = []
    for paragraph in value.split("\n"):
        line = ""
        for word in paragraph.split():
            candidate = f"{line} {word}".strip()
            if draw.textlength(candidate, font=face) <= width or not line:
                line = candidate
            else:
                lines.append(line)
                line = word
        lines.append(line)
    return lines


def screenshot(shot, caption, size):
    """A store screenshot in the typeface and colors of the Instagram slides
    (docs/screenshots/compose_instagram.py): a centered Open Sans ExtraBold
    headline in the dark ink, the subtitle below it, and the screen as a
    rounded card with a soft shadow. A screen too tall for the canvas runs off
    the bottom edge."""
    width, height = size
    # Laid out on a 1080 px wide slide; wide canvases (iPad) scale by height.
    unit = min(width / 1080, height / 1920)
    column = width - 2 * round(54 * unit)
    center = width / 2
    canvas = Image.new("RGBA", size, GREEN + (255,))
    draw = ImageDraw.Draw(canvas)

    # One size for every title, so a set looks even; a title too long for
    # one line wraps rather than shrinks.
    title_size = 64 * unit
    face = font(title_size, "ExtraBold", caption["title"])
    lines = lines_of(draw, caption["title"], face, column)
    while any(draw.textlength(line, font=face) > column for line in lines):
        title_size -= unit
        face = font(title_size, "ExtraBold", caption["title"])
        lines = lines_of(draw, caption["title"], face, column)
    line_height = round(face.size * 1.2)
    top = round(110 * unit)
    for index, line in enumerate(lines):
        # On the baseline, so that letters without ascenders keep the distance.
        draw.text((center, top + index * line_height + face.size * 0.74), line,
                  font=face, fill=INK, anchor="ms")
    y = top + len(lines) * line_height + round(18 * unit)

    sub = font(37 * unit, value=caption["subtitle"])
    for line in lines_of(draw, caption["subtitle"], sub, column):
        draw.text((center, y + sub.size * 0.74), line, font=sub, fill=MUTED, anchor="ms")
        y += round(sub.size * 1.35)

    # The same height on every screenshot of a set, unless the text is long.
    card_top = round(max(y + 64 * unit, 380 * unit))
    bottom_margin = round(70 * unit)
    card_width = round(min(width * 0.86, 930 * unit))
    card_height = round(card_width * shot.height / shot.width)
    visible = height - card_top
    if card_top + card_height > height - bottom_margin:
        # Runs off the bottom, but shows at least 80 % of the screen.
        if visible < card_height * 0.8:
            card_height = round(visible / 0.8)
            card_width = round(card_height * shot.width / shot.height)
    bleeds = card_top + card_height > height - bottom_margin

    draw.ellipse((round(width * 0.39), card_top + round(110 * unit),
                  round(width * 0.39 + 1300 * unit), card_top + round(1410 * unit)),
                 fill=LIGHT)

    card = shot.resize((card_width, card_height), Image.Resampling.LANCZOS).convert("RGBA")
    radius = round(card_width * 0.06)
    mask = Image.new("L", card.size)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, card_width - 1, card_height - 1 + (radius if bleeds else 0)),
        radius=radius, fill=255)
    card.putalpha(mask)
    left = (width - card_width) // 2
    shadow_mask = Image.new("L", size)
    shadow_mask.paste(mask, (left, card_top + round(16 * unit)))
    shadow_mask = shadow_mask.filter(ImageFilter.GaussianBlur(round(24 * unit)))
    shadow = Image.new("RGBA", size, INK + (0,))
    shadow.putalpha(shadow_mask.point(lambda alpha: round(alpha * 0.25)))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(card, (left, card_top))
    return canvas.convert("RGB")


def place_card(canvas, shot, center, height, angle, scale):
    height = round(height * scale)
    width = round(height * shot.width / shot.height)
    card = rounded(shot, width, height, round(17 * scale))
    card = card.rotate(angle, Image.Resampling.BICUBIC, expand=True)
    left = round(center[0] * scale) - card.width // 2
    top = round(center[1] * scale) - card.height // 2
    if (left < 0 or top < 0 or left + card.width > canvas.width
            or top + card.height > canvas.height):
        raise ValueError("Screenshot card extends beyond the creative canvas")
    mask = Image.new("L", canvas.size)
    mask.paste(card.getchannel("A"), (left, top + round(10 * scale)))
    mask = mask.filter(ImageFilter.GaussianBlur(round(14 * scale)))
    shadow = Image.new("RGBA", canvas.size, INK + (0,))
    shadow.putalpha(mask.point(lambda alpha: round(alpha * 0.19)))
    canvas.alpha_composite(shadow)
    canvas.alpha_composite(card, (left, top))


def creative(copy, captures, size):
    """Reflow the approved banner layout for the Header and Search aspect ratios."""
    width, height = size
    scale = width / 1024
    logical_height = height / scale
    offset = (logical_height - 500) / 2
    canvas = Image.new("RGBA", size, GREEN + (255,))
    draw = ImageDraw.Draw(canvas)

    def box(values):
        return tuple(round(value * scale) for value in values)

    def text(position, value, face, fill=INK):
        if draw.textlength(value, font=face) > 495 * scale:
            raise ValueError(f"Creative text exceeds its column: {value}")
        if is_arabic(value):
            # Arabic starts at the right edge of the column.
            draw.text(box((COLUMN_END, position[1])), value, font=face, fill=fill, anchor="rt")
            return
        draw.text(box(position), value, font=face, fill=fill, anchor="lt")

    draw.ellipse(box((600, -30, 1170, logical_height + 40)), fill=(132, 222, 181))
    title_size = 60
    headline = "".join(copy["headline"])
    face = font(title_size * scale, "ExtraBold", headline)
    while max(draw.textlength(line, font=face) for line in copy["headline"]) > 495 * scale:
        title_size -= 1
        face = font(title_size * scale, "ExtraBold", headline)
    second_width = draw.textlength(copy["headline"][1], font=face) / scale
    rtl = is_arabic(headline)
    left = COLUMN_END - second_width if rtl else 64
    draw.rounded_rectangle(box((left - 13, 207 + offset, left + 14 + second_width, 283 + offset)),
                           radius=round(13 * scale), fill=CREAM)
    # A smaller headline stays in the middle of its box.
    lower = (60 - title_size) * 0.4
    text((64, 141 + lower * 1.5 + offset), copy["headline"][0], face)
    text((64, 213 + lower + offset), copy["headline"][1], face)
    rule = COLUMN_END - 46 if rtl else 64
    draw.line(box((rule, 315 + offset, rule + 46, 315 + offset)),
              fill=INK, width=round(2 * scale))
    text((64, 333 + offset), copy["encryption"], font(17 * scale, "Bold", copy["encryption"]))
    text((64, 360 + offset), copy["privacy"], font(17 * scale, value=copy["privacy"]), MUTED)
    # Both screens at the same size, so neither looks scaled.
    card_height = min(logical_height * 0.78, 476)
    place_card(canvas, captures["01_chat_list"], (860, logical_height * 0.49),
               card_height, -8, scale)
    place_card(canvas, captures["02_face_filter"], (718, logical_height * 0.51),
               card_height, 7, scale)
    return canvas.convert("RGB")


def save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, format="PNG")
    with Image.open(path) as exported:
        if exported.mode != "RGB" or exported.size != image.size:
            raise ValueError(f"Invalid export: {path}")
    return {"path": str(path), "size": list(image.size)}


def overview(images, labels, path):
    gap, label_height = 20, 30
    thumbs = []
    for image in images:
        thumb = image.copy()
        thumb.thumbnail((260, 560), Image.Resampling.LANCZOS)
        thumbs.append(thumb)
    sheet = Image.new("RGB", (sum(image.width for image in thumbs) + gap * (len(thumbs) + 1),
                              max(image.height for image in thumbs) + gap * 2 + label_height),
                      (244, 248, 245))
    draw = ImageDraw.Draw(sheet)
    x = gap
    for image, label in zip(thumbs, labels):
        draw.text((x, gap), label, font=font(13), fill=INK, anchor="lt")
        sheet.paste(image, (x, gap + label_height))
        x += image.width + gap
    save(sheet, path)


def write_guide(output):
    lines = [
        "# App Store assets", "",
        "Each language has its own folder.", "",
        "| Asset | Location within each language folder | Size |",
        "| --- | --- | --- |",
    ]
    for placement, (width, height) in CREATIVES.items():
        lines.append(f"| {placement.title()} | `{placement}.png` | {width} × {height} |")
    for device, (width, height) in DEVICES.items():
        lines.append(f"| {device} screenshots | `{device}/` | {width} × {height} |")
    lines.extend([
        "", "Each device folder contains all configured screenshots. All upload images are opaque",
        "RGB PNGs. The iPad versions reuse the real iPhone captures and preserve their",
        "aspect ratios. Existing 6.9-inch screenshots remain directly in each language folder.",
        "", "Contact sheets for review are in `previews/`; these are not upload assets.",
        "`asset_manifest.json` lists the generated upload files and sizes.",
        "", "Regenerate from the repository root:", "", "```sh",
        "python3 scripts/generate_app_store_assets.py", "```", "",
        "The screenshot capture workflow also generates these assets automatically.", "",
    ])
    (output / "README.md").write_text("\n".join(lines))


def export_language(language, args, captions):
    locale = LOCALES[language]
    exports = []
    source_dir = args.raw_dir / language
    if not source_dir.is_dir():
        return exports
    captures = {
        name: load_capture(source_dir / f"{name}.png") for name in captions
        if (source_dir / f"{name}.png").is_file()
        and (source_dir / f"{name}.json").is_file()
    }
    if not captures:
        return exports
    target = args.output / language
    creatives = CREATIVES if {"01_chat_list", "02_face_filter"} <= captures.keys() else {}
    for placement, size in creatives.items():
        image = creative(COPY[locale], captures, size)
        exports.append(save(image, target / f"{placement}.png"))
        print(f"{language}: {placement} at {size[0]} x {size[1]}", flush=True)
    for device, size in DEVICES.items():
        images = []
        for name, localized in captions.items():
            if name not in captures:
                continue
            image = screenshot(captures[name], localized[language], size)
            exports.append(save(image, target / device / f"{name}.png"))
            images.append(image)
        overview(images, list(captures), args.output / "previews" / f"{device}-{language}.png")
        print(f"{language}: {len(images)} {device} screenshots at {size[0]} x {size[1]}",
              flush=True)
    return exports


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--raw-dir", type=Path,
                        default=ROOT / "build/store_screenshots/raw/ios")
    parser.add_argument("--captions", type=Path,
                        default=ROOT / "docs/screenshots/captions.json")
    parser.add_argument("--output", type=Path,
                        default=ROOT / "docs/screenshots/output/app-store")
    args = parser.parse_args()
    captions = json.loads(args.captions.read_text())
    # A few at a time, as each language holds large pictures in memory.
    with ProcessPoolExecutor(max_workers=4) as pool:
        results = pool.map(partial(export_language, args=args, captions=captions), LOCALES)
        exports = [export for language in results for export in language]
    if not exports:
        parser.error(f"No localized iPhone captures found in {args.raw_dir}")
    for export in exports:
        export["path"] = str(Path(export["path"]).relative_to(args.output))
    (args.output / "asset_manifest.json").write_text(json.dumps(exports, indent=2) + "\n")
    write_guide(args.output)
    print(f"Saved and checked {len(exports)} upload assets in {args.output}")


if __name__ == "__main__":
    main()

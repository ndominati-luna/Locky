#!/usr/bin/env python3
"""Draws the menu bar icon of Locky for Mac: the Locky logo, as large as a menu bar takes it.

At 17 x 14 points the logo looked dull next to the icons of the other apps: its feathers were
thinner than a pixel, even on a Retina screen, so the wings came out grey. At 22 x 18 points, the
most a menu bar takes without towering over its neighbours, the gap between two feathers is one
pixel of a Retina screen and the fine wings show. (On a plain screen that gap is half a pixel: the
wings stay softer there, the logo is still a third larger than it was.)

Two states, both template images (the menu bar tints them, light or dark):
- MenuBar: the iPhone is connected;
- MenuBarDisconnected: the iPhone is out of reach, the same logo, faded.

One picture per screen scale, each averaged from the large drawing straight to its own pixels, the
flat base of the padlock on a line of pixels. Run it on a Mac:

    python3 -I Tools/MenuBarIcon/make_menu_bar_icon.py [--sheet preview.png]

It reads LockyLogo.pdf (the vector logo of 2015, next to this script) and writes the two image sets
of Apps/Mac/Resources/Assets.xcassets. --sheet also writes a picture of every state on a light and
on a dark menu bar, at its real size and enlarged, to check a change of the settings below.
StatusMenuController gives the image the same size in points.
"""
import argparse
import json
import pathlib
import subprocess
import tempfile

from PIL import Image

# The picture, in points: the logo fills it (it is 1.21 times wider than tall).
WIDTH = 22
HEIGHT = 18
SCALES = (1, 2)
# The logo when the iPhone is out of reach.
OUT_OF_REACH_OPACITY = 0.5

# Working pixels per point: the drawing is made large, then averaged down to the screen scale.
FINE = 64
SOURCE_SIDE = 2048

here = pathlib.Path(__file__).resolve().parent
catalog = here.parents[1] / "Apps/Mac/Resources/Assets.xcassets"


def logo_shape() -> Image.Image:
    """The logo as a large mask, cropped to its edges."""
    with tempfile.TemporaryDirectory() as folder:
        png = pathlib.Path(folder) / "logo.png"
        subprocess.run(
            ["sips", "-s", "format", "png", "-Z", str(SOURCE_SIDE), str(here / "LockyLogo.pdf"), "--out", str(png)],
            check=True,
            capture_output=True,
        )
        # The PDF of 2015 carries a faint veil around the logo: only what is plainly drawn is kept.
        shape = Image.open(png).convert("RGBA").getchannel("A").point(lambda alpha: 255 if alpha > 128 else 0)
    return shape.crop(shape.getbbox())


def icon(shape: Image.Image, scale: int, opacity: float = 1) -> Image.Image:
    """The template image: black, its alpha is the logo."""
    width, height = WIDTH * FINE, HEIGHT * FINE
    ratio = min(width / shape.width, height / shape.height)
    size = (round(shape.width * ratio), round(shape.height * ratio))
    # Centered; the flat base of the padlock lands on a line of pixels, so that it stays sharp.
    pixel = FINE // scale
    bottom = round(((height + size[1]) / 2) / pixel) * pixel
    drawing = Image.new("L", (width, height), 0)
    drawing.paste(shape.resize(size, Image.LANCZOS), ((width - size[0]) // 2, bottom - size[1]))
    alpha = drawing.resize((WIDTH * scale, HEIGHT * scale), Image.BOX).point(lambda value: round(value * opacity))
    image = Image.new("RGBA", alpha.size, (0, 0, 0, 0))
    image.putalpha(alpha)
    return image


def write_image_set(name: str, shape: Image.Image, opacity: float) -> None:
    folder = catalog / f"{name}.imageset"
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in SCALES:
        filename = f"{name}.png" if scale == 1 else f"{name}@{scale}x.png"
        icon(shape, scale, opacity).save(folder / filename, optimize=True)
        images.append({"filename": filename, "idiom": "mac", "scale": f"{scale}x"})
    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")
    print(f"{folder.relative_to(catalog.parents[3])}: {', '.join(image['filename'] for image in images)}")


def write_sheet(path: pathlib.Path, shape: Image.Image) -> None:
    """Every state on a light and on a dark menu bar: real size, then enlarged."""
    bars = {(232, 232, 236): (20, 20, 22), (40, 44, 58): (245, 245, 247), (160, 152, 58): (245, 245, 247)}
    zoom, gap, margin = 12, 12, 4
    cells = []
    for opacity in (1, OUT_OF_REACH_OPACITY):
        for scale in SCALES:
            row = []
            for bar, tint in bars.items():
                cell = Image.new("RGB", ((WIDTH + 2 * margin) * scale, (HEIGHT + 2 * margin) * scale), bar)
                glyph = icon(shape, scale, opacity)
                cell.paste(Image.new("RGB", glyph.size, tint), (margin * scale, margin * scale), glyph)
                enlarged = cell.resize((cell.width * zoom // scale, cell.height * zoom // scale), Image.NEAREST)
                row.append((cell, enlarged))
            cells.append(row)
    large_width, large_height = (WIDTH + 2 * margin) * zoom, (HEIGHT + 2 * margin) * zoom
    small = (WIDTH + 2 * margin) * max(SCALES)
    sheet = Image.new(
        "RGB",
        (len(bars) * (small + gap + large_width + gap) + gap, len(cells) * (large_height + gap) + gap),
        (255, 255, 255),
    )
    for line, row in enumerate(cells):
        for column, (real, enlarged) in enumerate(row):
            x = gap + column * (small + gap + large_width + gap)
            y = gap + line * (large_height + gap)
            sheet.paste(real, (x, y + (large_height - real.height) // 2))
            sheet.paste(enlarged, (x + small + gap, y))
    sheet.save(path)
    print(f"sheet: {path}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Draws the menu bar icon of Locky for Mac.")
    parser.add_argument("--sheet", type=pathlib.Path, help="also writes a preview of every state to this PNG")
    arguments = parser.parse_args()
    shape = logo_shape()
    write_image_set("MenuBar", shape, 1)
    write_image_set("MenuBarDisconnected", shape, OUT_OF_REACH_OPACITY)
    if arguments.sheet:
        write_sheet(arguments.sheet, shape)


if __name__ == "__main__":
    main()

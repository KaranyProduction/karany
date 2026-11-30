"""Makes the Android launcher icon and splash images from logo.jpg (black
glyph on white), drawn in GLYPH_COLOR, and background.jpg (orange gradient).

    python make_icons.py    # needs Pillow; writes into android/app/src/main/res
"""
import pathlib

from PIL import Image, ImageDraw

HERE = pathlib.Path(__file__).parent
RES = HERE.parent.parent / "android/app/src/main/res"
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}

# Share of the 108 dp adaptive icon canvas the glyph's longer side takes:
# keeps it inside the 66 dp safe zone that every launcher mask shows.
GLYPH_IN_ICON = 0.46

GLYPH_COLOR = (255, 255, 255)


def glyph():
    """The logo as a GLYPH_COLOR glyph on transparency, cropped to its edges."""
    grey = Image.open(HERE / "logo.jpg").convert("L")
    # Dark is opaque. Near-white JPEG noise becomes fully transparent.
    alpha = grey.point(lambda v: max(0, min(255, round((235 - v) * 255 / 205))))
    mark = Image.new("RGBA", grey.size, (*GLYPH_COLOR, 255))
    mark.putalpha(alpha)
    return mark.crop(alpha.point(lambda v: 255 if v > 16 else 0).getbbox())


def centered(mark, size, share):
    """[mark] scaled so its longer side is [share] of a [size] square."""
    scale = size * share / max(mark.size)
    mark = mark.resize((round(mark.width * scale), round(mark.height * scale)),
                       Image.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(mark, ((size - mark.width) // 2, (size - mark.height) // 2), mark)
    return canvas


def background(size):
    return Image.open(HERE / "background.jpg").convert("RGBA").resize(
        (size, size), Image.LANCZOS)


def main():
    mark = glyph()
    for name, scale in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        folder.mkdir(exist_ok=True)
        # Adaptive icon layers: 108 dp.
        layer = round(108 * scale)
        centered(mark, layer, GLYPH_IN_ICON).save(folder / "ic_launcher_foreground.png")
        background(layer).convert("RGB").save(folder / "ic_launcher_background.png")
        # Before Android 8: one 48 dp image with rounded corners.
        legacy = round(48 * scale)
        icon = background(legacy)
        icon.alpha_composite(centered(mark, legacy, 0.62))
        mask = Image.new("L", (legacy, legacy), 0)
        ImageDraw.Draw(mask).rounded_rectangle(
            (0, 0, legacy - 1, legacy - 1), radius=round(legacy * 0.22), fill=255)
        icon.putalpha(mask)
        icon.save(folder / "ic_launcher.png")
        # Splash before Android 12: the glyph, 120 dp, over the gradient.
        drawable = RES / f"drawable-{name}"
        drawable.mkdir(exist_ok=True)
        splash = round(120 * scale)
        centered(mark, splash, 1.0).save(drawable / "splash_logo.png")
        # Status bar icon for notifications: the glyph in white, 24 dp with
        # 2 dp of padding, as Android asks.
        status = round(24 * scale)
        centered(mark, status, 20 / 24).save(drawable / "ic_stat_karany.png")
    # The glyph alone for the app, drawn on a gradient where a song has no
    # cover (lib/song_backdrop.dart).
    assets = HERE.parent.parent / "assets/images"
    assets.mkdir(parents=True, exist_ok=True)
    centered(mark, 384, 1.0).save(assets / "logo_glyph.png", optimize=True)
    # The website (docs/): the icon on the gradient, square; CSS rounds it.
    docs = HERE.parent.parent / "docs"
    docs.mkdir(exist_ok=True)
    for size, name in ((512, "icon.png"), (64, "favicon.png")):
        web = background(size)
        web.alpha_composite(centered(mark, size, 0.62))
        web.convert("RGB").save(docs / name, optimize=True)
    nodpi = RES / "drawable-nodpi"
    nodpi.mkdir(exist_ok=True)
    background(1080).convert("RGB").save(nodpi / "splash_background.jpg", quality=90)


if __name__ == "__main__":
    main()

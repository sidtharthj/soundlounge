"""Puts the README's pictures together from what `flutter test test/stereo/store_shots_test.dart` drew. Needs Pillow."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SHOTS, DOCS = ROOT / "app/build/shots", ROOT / "docs"
BACK, EDGE = (229, 226, 216), 28
POCKET = (300, 469)


def device(img, height, logical=POCKET):
    """The player cut out along its rounded body, [height] high."""
    img = img.convert("RGB")
    k = 4
    w, h = img.size
    r = (12 + min(28, max(12, min(logical) * 0.04))) * w / logical[0]
    mask = Image.new("L", (w * k // 2, h * k // 2), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, mask.width - 1, mask.height - 1), r * k / 2, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask.resize((w, h), Image.LANCZOS))
    return out.resize((round(w * height / h), height), Image.LANCZOS)


def card(size):
    big = Image.new("L", (size[0] * 3, size[1] * 3), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, big.width - 1, big.height - 1), EDGE * 3, fill=255)
    out = Image.new("RGBA", size, BACK + (0,))
    out.paste(BACK + (255,), (0, 0), big.resize(size, Image.LANCZOS))
    return out


def put(canvas, img, x, y, shadow=16):
    dark = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    dark.paste((32, 28, 20, 120), (x + shadow // 3, y + shadow), img.getchannel("A"))
    canvas.alpha_composite(dark.filter(ImageFilter.GaussianBlur(shadow)))
    canvas.alpha_composite(img, (x, y))


def save(img, path):
    """In full color: the soft shadows would show steps otherwise."""
    img.save(path, optimize=True)


def shot(name):
    return Image.open(SHOTS / f"store_{name}.png")


# Three players, the one with the tape in front.
hero = card((1400, 840))
side, front = 600, 710
left, right, mid = device(shot("song"), side), device(shot("search"), side), device(shot("tape"), front)
put(hero, left, 700 - mid.width // 2 - left.width - 26, 132)
put(hero, right, 700 + mid.width // 2 + 26, 132)
put(hero, mid, 700 - mid.width // 2, 60, 22)
save(hero, DOCS / "device.png")

for name in ("stereo", "stereo_song"):
    save(shot(name).convert("RGB").resize((1536, 864), Image.LANCZOS), DOCS / f"{name}.png")

colors = card((1400, 400))
for i in range(6):
    d = device(shot(f"color_{i}"), 320)
    put(colors, d, 60 + round(i * (1280 - d.width) / 5), 36, 10)
save(colors, DOCS / "colors.png")

# The deck, moving. One palette for all, or the colors would flicker.
frames = []
for f in sorted((SHOTS / "store_deck").glob("*.png")):
    c = Image.new("RGBA", (400, 560), BACK + (255,))
    d = device(Image.open(f), 500)
    put(c, d, (400 - d.width) // 2, 24, 12)
    frames.append(c.convert("RGB"))
strip = Image.new("RGB", (400 * 4, 560))
for i, n in enumerate((0, len(frames) // 3, len(frames) // 2, len(frames) - 1)):
    strip.paste(frames[n], (400 * i, 0))
palette = strip.quantize(160, method=Image.Quantize.MEDIANCUT)
frames = [f.quantize(palette=palette, dither=Image.Dither.NONE) for f in frames]
frames[0].save(DOCS / "tape.gif", save_all=True, append_images=frames[1:], duration=70, loop=0, optimize=True)

for f in sorted(DOCS.glob("*.png")) + [DOCS / "tape.gif"]:
    print(f.name, Image.open(f).size, f.stat().st_size // 1024, "KB")

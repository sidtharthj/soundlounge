"""Draws the PhonL icon and writes every size the platforms need.

Run with Python 3 and Pillow:  python make_icon.py
Everything is drawn here; there is no source artwork. The letters are Pixelify Sans, as on the app's own screen.
"""
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
SHELL, SHADOW = (0x4A, 0x6A, 0xA8), (0x2A, 0x41, 0x72)
METAL, ACCENT = (0xC9, 0xCD, 0xD3), (0xF0, 0x67, 0x2A)
BEZEL, PAPER, INK = (0x15, 0x1C, 0x2A), (0xD9, 0xDE, 0xCB), (0x1E, 0x2A, 0x25)
WHITE, BLACK = (255, 255, 255), (0, 0, 0)


def mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def diagonal(n, a, b):
    ramp = Image.linear_gradient("L").resize((n, n))
    both = Image.blend(ramp, ramp.rotate(90), 0.5)
    return Image.composite(Image.new("RGB", (n, n), b), Image.new("RGB", (n, n), a), both).convert("RGBA")


def disc(img, cx, cy, r, fill):
    ImageDraw.Draw(img).ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill)


def metal(n, r):
    """A disc of turned metal: brightness follows the angle."""
    side = int(r * 2)
    lobes = [(0, 0.0), (45, 0.22), (87, 0.0), (135, -0.17), (180, 0.0), (225, 0.6), (267, 0.0), (315, -0.17), (360, 0.0)]
    face = Image.new("RGBA", (side, side), METAL + (255,))
    d = ImageDraw.Draw(face)
    for a in range(0, 360, 2):
        for (a0, v0), (a1, v1) in zip(lobes, lobes[1:]):
            if a0 <= a < a1:
                v = v0 + (v1 - v0) * (a - a0) / (a1 - a0)
        d.pieslice((-side, -side, side * 2, side * 2), a - 0.5, a + 2.5,
                   fill=mix(METAL, WHITE if v > 0 else BLACK, abs(v)) + (255,))
    mask = Image.new("L", (side, side), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, side - 1, side - 1), fill=255)
    face.putalpha(mask)
    return face


def letters(size):
    f = ImageFont.truetype(str(HERE.parent / "fonts" / "PixelifySans.ttf"), round(size))
    f.set_variation_by_axes([700])
    return f


# The player, as shares of its height: a slender body with a screen above the wheel.
SLIM = 0.60


def player(n, small=False, name="PL"):
    """The player standing upright, n high, on nothing."""
    w = round(n * SLIM)
    r = n * (0.075 if not small else 0.09)

    def slab(size, radius, a, b):
        face = Image.linear_gradient("L").resize(size)
        side = Image.linear_gradient("L").rotate(90).resize(size)
        ramp = Image.blend(face, side, 0.5)
        out = Image.composite(Image.new("RGB", size, b), Image.new("RGB", size, a), ramp).convert("RGBA")
        mask = Image.new("L", size, 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius, fill=255)
        out.putalpha(mask)
        return out

    # The steel back shows as a thin bright rim around the front.
    img = slab((w, n), r, mix(METAL, WHITE, 0.55), mix(METAL, BLACK, 0.38))
    rim = max(1, round(n * (0.011 if not small else 0.02)))
    if not small:
        gap = max(1, round(n * 0.004))
        img.alpha_composite(slab((w - 2 * rim, n - 2 * rim), r - rim, mix(SHADOW, BLACK, 0.5), mix(SHADOW, BLACK, 0.5)), (rim, rim))
        rim += gap
    img.alpha_composite(slab((w - 2 * rim, n - 2 * rim), r - rim, mix(SHELL, WHITE, 0.08), SHADOW), (rim, rim))
    d = ImageDraw.Draw(img)

    def box(x0, y0, x1, y1, radius, fill):
        d.rounded_rectangle((x0 * w, y0 * n, x1 * w - 1, y1 * n - 1), radius * n, fill=fill)

    if small:  # 16 to 32 px: fewer, larger parts
        box(0.14, 0.09, 0.86, 0.41, 0.02, PAPER)
        cy, share, hub = 0.690, 0.37, 0.42
        top, bottom = 0.115, 0.385
    else:
        box(0.105, 0.062, 0.895, 0.418, 0.026, BEZEL)
        box(0.150, 0.089, 0.850, 0.391, 0.010, PAPER)
        cy, share, hub = 0.690, 0.370, 0.36
        top, bottom = 0.122, 0.300
        # A level meter below the name, in screen dots.
        dots, left, right = 11, 0.195, 0.805
        step = (right - left) / dots
        for i, h in enumerate([1, 2, 1, 2, 3, 2, 3, 2, 1, 2, 1]):
            for j in range(h):
                x, y = left + i * step, 0.371 - (j + 1) * 0.0165
                d.rectangle((x * w, y * n, (x + step * 0.74) * w, (y + 0.0115) * n), fill=INK if i < 7 else mix(PAPER, INK, 0.33))

    # The name fills its height exactly, whatever the face's own margins are.
    if name:
        probe = letters(1000).getbbox(name)
        f = letters(1000 * (bottom - top) * n / (probe[3] - probe[1]))
        x0, y0, x1, y1 = f.getbbox(name)
        d.text((w / 2 - (x0 + x1) / 2, (top + bottom) / 2 * n - (y0 + y1) / 2), name, font=f, fill=INK)

    cx, wy, rr = w / 2, cy * n, share * w
    disc(img, cx, wy, rr * 1.045, mix(SHADOW, BLACK, 0.55) + (255,))
    img.alpha_composite(metal(n, rr), (round(cx - rr), round(wy - rr)))
    if not small:
        ring = rr * 0.86
        d.ellipse((cx - ring, wy - ring, cx + ring, wy + ring), outline=mix(METAL, BLACK, 0.3), width=max(1, int(rr * 0.022)))
        for i in range(60):
            a = i * math.pi / 30
            d.line((cx + math.cos(a) * rr * 0.89, wy + math.sin(a) * rr * 0.89,
                    cx + math.cos(a) * rr * 0.97, wy + math.sin(a) * rr * 0.97),
                   fill=mix(METAL, BLACK, 0.28), width=max(1, int(rr * 0.024)))
        a = math.radians(-50)
        for size, c in ((0.115, mix(METAL, BLACK, 0.6)), (0.072, ACCENT)):
            for t in range(41):
                s = 0.80 + 0.13 * t / 40
                disc(img, cx + math.cos(a) * rr * s, wy + math.sin(a) * rr * s, rr * size / 2, c)
    hr = hub * rr
    disc(img, cx, wy, hr * 1.12, mix(METAL, BLACK, 0.68) + (255,))
    button = diagonal(round(hr * 2), mix(ACCENT, WHITE, 0.16), mix(ACCENT, BLACK, 0.14))
    mask = Image.new("L", button.size, 0)
    ImageDraw.Draw(mask).ellipse((0, 0, button.width - 1, button.height - 1), fill=255)
    button.putalpha(mask)
    img.alpha_composite(button, (round(cx - hr), round(wy - hr)))
    return img


def background(n):
    """The plate behind the player where the system wants a full one."""
    return diagonal(n, (0xF2, 0xEF, 0xE6), (0xD3, 0xCE, 0xBF))


def standing(canvas, height, small=False, shadow=True, name="PL"):
    """Puts the player in the middle of [canvas], [height] of it high."""
    n = canvas.width
    one = player(round(n * height), small, name)
    at = ((n - one.width) // 2, (n - one.height) // 2)
    if shadow:
        soft = Image.new("L", canvas.size, 0)
        soft.paste(one.getchannel("A").point(lambda v: v * 90 // 255), (at[0], at[1] + round(n * 0.018)))
        dark = Image.new("RGBA", canvas.size, (0x20, 0x1C, 0x14, 255))
        dark.putalpha(soft.filter(ImageFilter.GaussianBlur(n * 0.018)))
        canvas.alpha_composite(dark)
    canvas.alpha_composite(one, at)
    return canvas


def finer(size):
    return size * (16 if size <= 48 else 8 if size <= 128 else 4 if size <= 512 else 2)


def icon(size, small=False):
    """The player alone, as high as the icon."""
    n = finer(size)
    tiny = size == 16
    out = standing(Image.new("RGBA", (n, n), (0, 0, 0, 0)), 1.0, small, shadow=False, name="" if tiny else "PL").resize(
        (size, size), Image.LANCZOS)
    if tiny:  # Shrunk letters would be a smudge, so these are set dot by dot.
        d = ImageDraw.Draw(out)
        d.rectangle((4, 1, 11, 7), fill=PAPER)
        for y, row in enumerate(["##..#.", "#.#.#.", "##..#.", "#...#.", "#...##"]):
            for x, c in enumerate(row):
                if c == "#":
                    out.putpixel((5 + x, 2 + y), INK + (255,))
    return out


def tile(size, margin=0.0, small=False, radius=0.225, height=0.80):
    """The player on a plate with round corners."""
    n = finer(size)
    m = round(n * margin)
    plate = standing(background(n - 2 * m), height, small)
    mask = Image.new("L", plate.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, plate.width - 1, plate.height - 1), plate.width * radius, fill=255)
    plate.putalpha(mask)
    out = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    out.alpha_composite(plate, (m, m))
    return out.resize((size, size), Image.LANCZOS)


def main():
    icon(1024).save(HERE.parent / "icon.png", optimize=True)

    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    images = [icon(s, small=s <= 32) for s in sizes]
    images[-1].save(HERE / "app_icon.ico", sizes=[(s, s) for s in sizes], append_images=images[:-1])

    mac = HERE / "macos"
    mac.mkdir(exist_ok=True)
    for s in (16, 32, 64, 128, 256, 512, 1024):
        tile(s, margin=0.0 if s <= 16 else 0.098, small=s <= 32, height=0.9 if s <= 32 else 0.80).save(
            mac / f"app_icon_{s}.png", optimize=True)

    # Adaptive layers are 108 units wide; only the middle 66 are always visible.
    android = HERE / "android"
    android.mkdir(exist_ok=True)
    background(432).convert("RGB").save(android / "ic_launcher_background.png", optimize=True)
    standing(Image.new("RGBA", (432 * 4,) * 2, (0, 0, 0, 0)), 0.52).resize((432, 432), Image.LANCZOS).save(
        android / "ic_launcher_foreground.png", optimize=True)
    for name, s in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
        tile(s, height=0.84).save(android / f"ic_launcher_{name}.png", optimize=True)


if __name__ == "__main__":
    main()

"""Draws the SoundLounge icon and writes every size the platforms need.

Run with Python 3 and Pillow:  python make_icon.py
Everything is drawn here; there is no source artwork.
"""
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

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


def parts(n, k, small):
    """Screen and wheel on a transparent square of n, drawn within the middle k of it."""
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    o, u = n * (1 - k) / 2, n * k  # origin and unit

    def box(x0, y0, x1, y1, r, fill):
        d.rounded_rectangle((o + x0 * u, o + y0 * u, o + x1 * u, o + y1 * u), r * u, fill=fill)

    if small:  # 16 to 24 px: fewer, larger parts
        box(0.10, 0.09, 0.90, 0.38, 0.05, BEZEL)
        box(0.17, 0.15, 0.83, 0.32, 0.0, PAPER)
        cy, r, hub = 0.685, 0.265, 0.115
    else:
        box(0.115, 0.085, 0.885, 0.375, 0.035, BEZEL)
        box(0.150, 0.120, 0.850, 0.340, 0.008, PAPER)
        # A level meter, in screen dots.
        q = 0.0275
        for i, h in enumerate([2, 4, 3, 5, 6, 4, 5, 3, 4, 2, 3, 1]):
            x = 0.185 + i * q * 1.93
            for j in range(h):
                y = 0.313 - (j + 1) * q
                tone = INK if i < 8 else mix(PAPER, INK, 0.33)
                d.rectangle((o + x * u, o + y * u, o + (x + q * 1.35) * u, o + (y + q * 0.72) * u), fill=tone)
        cy, r, hub = 0.675, 0.262, 0.098
    cx, wy, rr = o + 0.5 * u, o + cy * u, r * u
    disc(img, cx, wy, rr * 1.045, mix(SHADOW, BLACK, 0.55) + (255,))
    face = metal(n, rr)
    img.alpha_composite(face, (int(cx - rr), int(wy - rr)))
    if not small:
        rim = rr * 0.86
        d.ellipse((cx - rim, wy - rim, cx + rim, wy + rim), outline=mix(METAL, BLACK, 0.3), width=max(1, int(rr * 0.022)))
        for i in range(72):
            a = i * math.pi / 36
            d.line((cx + math.cos(a) * rr * 0.89, wy + math.sin(a) * rr * 0.89,
                    cx + math.cos(a) * rr * 0.97, wy + math.sin(a) * rr * 0.97),
                   fill=mix(METAL, BLACK, 0.28), width=max(1, int(rr * 0.022)))
        a = math.radians(-50)
        for w, c in ((0.115, mix(METAL, BLACK, 0.6)), (0.072, ACCENT)):
            p, q = 0.80, 0.93
            for t in range(41):
                s = p + (q - p) * t / 40
                disc(img, cx + math.cos(a) * rr * s, wy + math.sin(a) * rr * s, rr * w / 2, c)
    hr = hub * u
    disc(img, cx, wy, hr * 1.12, mix(METAL, BLACK, 0.68) + (255,))
    button = diagonal(int(hr * 2), mix(ACCENT, WHITE, 0.16), mix(ACCENT, BLACK, 0.14))
    mask = Image.new("L", button.size, 0)
    ImageDraw.Draw(mask).ellipse((0, 0, button.width - 1, button.height - 1), fill=255)
    button.putalpha(mask)
    img.alpha_composite(button, (int(cx - hr), int(wy - hr)))
    return img


def background(n):
    return diagonal(n, SHELL, SHADOW)


def icon(size, margin=0.0, small=False, radius=0.215):
    n = size * (16 if size <= 48 else 8 if size <= 128 else 4 if size <= 512 else 2)
    m = round(n * margin)
    body = n - 2 * m
    plate = background(body)
    edge = ImageDraw.Draw(plate)
    if not small:
        w = max(1, int(body * 0.012))
        ring = Image.new("L", (body, body), 0)
        ImageDraw.Draw(ring).rounded_rectangle((0, 0, body - 1, body - 1), body * radius, outline=255, width=w)
        ramp = Image.linear_gradient("L").resize((body, body))
        ramp = Image.blend(ramp, ramp.rotate(90), 0.5)
        light = Image.new("RGBA", (body, body), mix(SHELL, WHITE, 0.45) + (255,))
        dark = Image.new("RGBA", (body, body), mix(SHADOW, BLACK, 0.45) + (255,))
        plate.paste(Image.composite(dark, light, ramp), (0, 0), ring)
    del edge
    plate.alpha_composite(parts(body, 1.0, small))
    mask = Image.new("L", (body, body), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, body - 1, body - 1), body * radius, fill=255)
    plate.putalpha(ImageChops.multiply(plate.getchannel("A"), mask))
    out = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    out.alpha_composite(plate, (m, m))
    return out.resize((size, size), Image.LANCZOS)


def main():
    icon(1024).save(HERE.parent / "icon.png", optimize=True)

    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    images = [icon(s, small=s <= 24) for s in sizes]
    images[-1].save(HERE / "app_icon.ico", sizes=[(s, s) for s in sizes], append_images=images[:-1])

    mac = HERE / "macos"
    mac.mkdir(exist_ok=True)
    for s in (16, 32, 64, 128, 256, 512, 1024):
        icon(s, margin=0.0 if s <= 16 else 0.098, small=s <= 32, radius=0.225).save(mac / f"app_icon_{s}.png", optimize=True)

    # Adaptive layers are 108 units wide; only the middle 66 are always visible.
    android = HERE / "android"
    android.mkdir(exist_ok=True)
    background(432).convert("RGB").save(android / "ic_launcher_background.png", optimize=True)
    parts(432 * 4, 0.64, False).resize((432, 432), Image.LANCZOS).save(android / "ic_launcher_foreground.png", optimize=True)
    for name, s in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
        icon(s).save(android / f"ic_launcher_{name}.png", optimize=True)


if __name__ == "__main__":
    main()

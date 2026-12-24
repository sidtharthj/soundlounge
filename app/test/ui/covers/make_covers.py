"""Invented record covers for the screen pictures. Needs Pillow and numpy."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE, N = Path(__file__).resolve().parent, 480
rng = np.random.default_rng(5)
Y, X = np.mgrid[0:N, 0:N] / N


def save(a, name):
    img = a if isinstance(a, Image.Image) else Image.fromarray(np.clip(a, 0, 255).astype("uint8"))
    img.convert("RGB").save(HERE / name, quality=82)


# Night bus: a lit window in the rain.
img = Image.new("RGB", (N, N), (16, 20, 44))
d = ImageDraw.Draw(img)
for i in range(60):
    x, y, r = rng.integers(0, N), rng.integers(0, N), int(rng.integers(6, 34))
    c = [(240, 170, 70), (220, 80, 60), (90, 130, 210), (250, 230, 180)][rng.integers(0, 4)]
    d.ellipse((x - r, y - r, x + r, y + r), fill=c)
img = img.filter(ImageFilter.GaussianBlur(9))
d = ImageDraw.Draw(img)
d.ellipse((165, 130, 315, 300), fill=(14, 14, 26))
d.polygon([(90, 480), (150, 320), (330, 320), (395, 480)], fill=(14, 14, 26))
d.arc((150, 112, 330, 320), 180, 360, fill=(235, 225, 205), width=14)
d.rounded_rectangle((140, 205, 172, 275), 12, fill=(235, 225, 205))
d.rounded_rectangle((308, 205, 340, 275), 12, fill=(235, 225, 205))
save(img, "night.jpg")

# Mountains at dawn.
sky = np.stack([250 - 90 * Y, 190 - 60 * Y, 150 + 40 * Y], -1)
for k in range(5):
    ridge = 0.38 + k * 0.12 + 0.05 * np.sin(X * (5 + 3 * k) + k * 2.1) + 0.02 * np.sin(X * 31 + k)
    sky = np.where((Y > ridge)[..., None], np.array([170 - 34 * k, 110 - 20 * k, 140 - 20 * k]) + 60 * (Y - ridge)[..., None], sky)
sky = np.where((((X - 0.66) ** 2 + (Y - 0.25) ** 2) < 0.011)[..., None], np.array([255, 246, 220]), sky)
save(sky, "dawn.jpg")

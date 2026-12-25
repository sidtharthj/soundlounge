"""Writes the sounds of the wheel, the knobs and the keys, three takes of each. Standard library only.

Small hard things touching: a handful of high tones that do not belong together, as in a ceramic tile, a low knock
for the body underneath, and a breath of noise at the moment of contact. Made loud: the app plays them at 60 percent
until the user sets another level.
"""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 44100
HERE = Path(__file__).parent

# name: (length in s, peak, tones as (Hz, decay, level), knock as (Hz, decay, level), noise, second contact as (s, level))
SOUNDS = {
    # Two tiles put together: the press of the wheel's centre and of a row.
    "press": (0.075, 0.80, [(2130, 150, 1.0), (3410, 205, 0.7), (5230, 300, 0.45), (7640, 430, 0.25)], (330, 85, 0.75), 0.5, (0.0075, 0.42)),
    # The same tiles, taken apart: lower and softer.
    "back": (0.080, 0.67, [(1690, 140, 1.0), (2780, 190, 0.6), (4310, 290, 0.3)], (265, 80, 0.9), 0.4, (0.0110, 0.55)),
    # A fingernail along the edge of a tile.
    "wheel": (0.020, 0.27, [(3620, 520, 1.0), (5710, 700, 0.6)], (900, 420, 0.4), 0.35, None),
    # The ratchet of a metal knob.
    "volume": (0.018, 0.32, [(4180, 640, 1.0), (6890, 820, 0.7), (9300, 1000, 0.3)], (1100, 420, 0.7), 0.4, (0.0032, 0.35)),
    # A larger, rounder detent for moving through a list.
    "scroll": (0.034, 0.38, [(1480, 330, 1.0), (2630, 430, 0.6), (4400, 620, 0.25)], (240, 170, 0.9), 0.3, None),
    # A heavy key reaching the bottom, and coming back up.
    "key": (0.110, 0.88, [(1240, 125, 0.9), (2070, 165, 0.8), (3330, 240, 0.45), (5600, 380, 0.2)], (172, 52, 1.2), 0.6, (0.0060, 0.35)),
    "release": (0.055, 0.38, [(1760, 220, 1.0), (2940, 290, 0.6), (4700, 420, 0.3)], (300, 130, 0.5), 0.35, None),
}

# Presses are touched with a fingertip, so their edge is rounded off. The wheel and the knobs stay crisp.
ROUNDED = {"press", "back", "key", "release"}


def take(seconds, tones, knock, noise, again, rnd, rounded):
    out = [0.0] * int(RATE * seconds)
    detune = 1 + rnd.uniform(-0.03, 0.03)

    def contact(at, level):
        hiss = 0.0
        phases = [rnd.uniform(0, 0.6) for _ in tones]
        for j in range(int(at * RATE), len(out)):
            t = j / RATE - at
            v = sum(a * math.sin(2 * math.pi * f * detune * t + p) * math.exp(-t * d) for (f, d, a), p in zip(tones, phases))
            f, d, a = knock
            v += a * math.sin(2 * math.pi * f * (1 + 0.5 * math.exp(-t * 300)) * t) * math.exp(-t * d)
            hiss = 0.35 * hiss + 0.65 * rnd.uniform(-1, 1)
            v += (0.45 if rounded else 1) * noise * hiss * math.exp(-t * 1300)
            # Not from nothing to everything at once, which crackles.
            out[j] += level * v * min(1.0, t * (2500 if rounded else 6000))

    contact(0.0, 1.0)
    if again:
        contact(again[0] * rnd.uniform(0.85, 1.2), again[1])
    if rounded:
        # Everything above about 2.6 kHz becomes gradually softer.
        k, held = 1 - math.exp(-2 * math.pi * 2600 / RATE), 0.0
        for j, v in enumerate(out):
            held += k * (v - held)
            out[j] = held
    return out


for name, (seconds, peak, tones, knock, noise, again) in SOUNDS.items():
    for n in (1, 2, 3):
        rnd = random.Random(f"{name}{n}")
        out = take(seconds, tones, knock, noise, again, rnd, name in ROUNDED)
        k, fade = peak * rnd.uniform(0.9, 1.0) / max(map(abs, out)), RATE * seconds * 0.25
        data = [int(v * k * min(1.0, (len(out) - i) / fade) * 32767) for i, v in enumerate(out)]
        with wave.open(str(HERE / f"{name}_{n}.wav"), "wb") as w:
            w.setparams((1, 2, RATE, 0, "NONE", ""))
            w.writeframes(struct.pack(f"<{len(data)}h", *data))

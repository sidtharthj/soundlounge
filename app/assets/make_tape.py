"""Writes the sounds of the cassette deck: tape_load, tape_turn, tape_rewind and tape_stop. Standard library only."""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 22050
FINE = 44100
random.seed(7)


def blank(seconds):
    return [0.0] * int(RATE * seconds)


def thunk(out, at, tone, level, decay=60.0, rattle=0.5):
    """Plastic hitting plastic: a low damped tone, a higher one, and a burst of noise."""
    noise = 0.0
    for i in range(int(RATE * 0.16)):
        t, j = i / RATE, int(at * RATE) + i
        if j >= len(out):
            break
        noise = 0.6 * noise + 0.4 * random.uniform(-1, 1)
        out[j] += level * (0.7 * math.sin(2 * math.pi * tone * t) * math.exp(-t * decay)
                           + 0.3 * math.sin(2 * math.pi * tone * 5.3 * t) * math.exp(-t * decay * 3)
                           + rattle * noise * math.exp(-t * 190))


def slide(out, at, seconds, level):
    """The shell going along its guides: soft noise that swells and fades."""
    low = 0.0
    n = int(RATE * seconds)
    for i in range(n):
        low = 0.72 * low + 0.28 * random.uniform(-1, 1)
        j = int(at * RATE) + i
        if j < len(out):
            out[j] += level * low * math.sin(math.pi * i / n) ** 1.5 * (0.8 + 0.2 * math.sin(i / RATE * 2 * math.pi * 31))


def whirr(out, at, seconds, level, start=1.0, end=1.0):
    """A small motor and the reels it turns, going from one speed to the other."""
    phase, low = 0.0, 0.0
    n = int(RATE * seconds)
    for i in range(n):
        k = i / n
        speed = start + (end - start) * k
        phase += speed / RATE
        low = 0.8 * low + 0.2 * random.uniform(-1, 1)
        edge = min(1.0, i / (RATE * 0.05), (n - i) / (RATE * 0.05))
        v = (0.30 * math.sin(2 * math.pi * 236 * phase) + 0.16 * math.sin(2 * math.pi * 473 * phase + 0.4)
             + 0.10 * math.sin(2 * math.pi * 1180 * phase)
             + 0.55 * low * (0.65 + 0.35 * math.sin(2 * math.pi * 23 * phase)))
        j = int(at * RATE) + i
        if j < len(out):
            out[j] += level * edge * v


# A cassette going into a deck, one touch of plastic after the other. Each: when (s), then for seven ranges of pitch how
# loud it is and after how many ms little of it is left, then the pitches at which that part rings. Measured from a deck.
RANGES = [(100, 250), (250, 500), (500, 1000), (1000, 2000), (2000, 4000), (4000, 8000), (8000, 14000)]
LATCH = [
    (0.068, [4, 12, 69, 111, 117, 188, 89], [9, 20, 4, 6, 10, 4, 4], [1195, 1892, 2932, 4593]),
    (0.095, [2, 12, 11, 14, 20, 15, 5], [2, 5, 5, 7, 8, 11, 13], []),
    (0.126, [1, 1, 2, 4, 6, 7, 1], [13, 18, 9, 3, 13, 10, 18], []),
]
SHELL = [
    (0.274, [2, 2, 5, 5, 8, 12, 1], [3, 2, 2, 5, 4, 5, 5], [840, 1224, 4122]),
    (0.281, [2, 6, 5, 4, 3, 5, 0], [2, 10, 10, 10, 8, 4, 10], [269]),
    (0.305, [1, 4, 11, 18, 9, 1, 0], [16, 5, 7, 4, 4, 26, 26], [840, 1382]),
    (0.334, [2, 2, 3, 3, 2, 2, 0], [18, 18, 3, 18, 18, 18, 18], []),
    (0.355, [5, 14, 46, 31, 28, 30, 3], [13, 7, 5, 5, 6, 5, 14], [322, 720, 1561]),
    (0.382, [2, 14, 7, 5, 9, 4, 1], [2, 7, 10, 3, 4, 5, 6], [269]),
    (0.399, [2, 3, 4, 3, 1, 2, 0], [12, 12, 3, 11, 12, 12, 12], []),
    (0.422, [1, 4, 1, 1, 1, 1, 0], [11, 10, 2, 11, 11, 11, 11], [298]),
]
SEAT = [
    (0.560, [1, 3, 8, 7, 9, 22, 4], [13, 6, 10, 11, 7, 4, 6], [451, 720, 4998]),
    (0.617, [1, 3, 10, 17, 10, 2, 1], [3, 7, 7, 5, 8, 10, 10], [823, 1394]),
    (0.701, [12, 15, 2, 1, 1, 1, 0], [6, 8, 3, 2, 7, 8, 8], [269, 410]),
    (0.717, [2, 5, 2, 1, 2, 2, 1], [19, 17, 19, 7, 19, 19, 10], [269]),
]
HINGE = [
    (0.957, [1, 2, 3, 2, 7, 5, 1], [22, 7, 14, 4, 4, 4, 2], [752, 2569]),
    (1.012, [0, 1, 3, 6, 3, 1, 0], [33, 16, 8, 2, 13, 2, 33], [1573, 2648]),
    (1.048, [1, 3, 6, 8, 46, 23, 6], [6, 6, 3, 6, 3, 5, 2], [2540, 3676]),
    (1.057, [1, 3, 8, 13, 28, 8, 1], [5, 5, 2, 5, 2, 5, 5], [3096]),
    (1.081, [1, 8, 10, 11, 36, 47, 5], [28, 5, 16, 15, 7, 2, 7], [773, 3618, 4790]),
]
DOOR = [
    (1.230, [5, 15, 10, 41, 100, 125, 56], [13, 6, 13, 9, 8, 7, 6], [2200, 4769, 6011]),
    (1.246, [5, 9, 21, 11, 14, 18, 3], [5, 5, 3, 5, 5, 4, 5], [682]),
    (1.257, [6, 11, 7, 9, 10, 10, 3], [2, 2, 15, 6, 14, 11, 15], []),
    (1.275, [4, 9, 3, 2, 3, 4, 2], [2, 7, 7, 7, 7, 7, 6], [269]),
    (1.301, [5, 3, 2, 2, 2, 2, 1], [5, 5, 3, 2, 9, 9, 9], []),
]
KEY = [
    (1.453, [4, 6, 28, 13, 19, 14, 4], [8, 2, 7, 10, 6, 5, 2], [518, 679, 820, 1362]),
    (1.469, [3, 7, 6, 2, 2, 1, 1], [5, 5, 5, 5, 5, 5, 5], [474]),
    (1.487, [2, 3, 4, 1, 2, 1, 0], [5, 5, 5, 2, 5, 5, 5], []),
    (1.733, [12, 14, 1, 1, 1, 1, 0], [6, 14, 8, 20, 30, 30, 30], [180, 266, 407]),
]
_plastic = random.Random(3)


def rings(pitch, width, n, falls):
    """Noise that rings at a pitch and dies away, at most 1 loud."""
    turn, r = 2 * math.pi * pitch / FINE, math.exp(-math.pi * width / FINE)
    a, b, one, two, out = 2 * r * math.cos(turn), -r * r, 0.0, 0.0, []
    # Led in, so that it is ringing by the time it is heard.
    for i in range(-400, n):
        now = _plastic.uniform(-1, 1) + a * one + b * two
        one, two = now, one
        if i >= 0:
            t = 1000 * i / FINE / falls
            out.append(now * (0.88 * math.exp(-1.14 * t) + 0.12 * math.exp(-0.25 * t)) * min(1.0, (i + 1) / 14))
    top = max(map(abs, out))
    return [v / top for v in out]


def touch(out, contacts, at=0.0, level=1.0):
    for when, loud, falls, pitches in contacts:
        for (low, high), much, ms in zip(RANGES, loud, falls):
            if not much:
                continue
            own = [p for p in pitches if low <= p < high]
            parts = [(p, 90, 0.75) for p in own] + [((low * high) ** 0.5, (high - low) * 0.7, 0.55 if own else 1.0)]
            first, n = int((at + when) * FINE), int(FINE * 0.001 * min(110, 14 * ms))
            for pitch, width, share in parts:
                for i, v in enumerate(rings(pitch, width, n, ms)):
                    if first + i < len(out):
                        out[first + i] += level * much / 188 * share * v


def save(name, out, rate=RATE, top=0.5):
    peak = max(abs(v) for v in out)
    k = top / peak
    fade = int(rate * 0.01)
    data = [int(v * k * min(1.0, (len(out) - i) / fade) * 32767) for i, v in enumerate(out)]
    with wave.open(str(Path(__file__).with_name(f"{name}.wav")), "wb") as w:
        w.setparams((1, 2, rate, 0, "NONE", ""))
        w.writeframes(struct.pack(f"<{len(data)}h", *data))


# The moments match the picture in lib/screens/deck_view.dart.
load = [0.0] * int(FINE * 1.8)
for part in (LATCH, SHELL, SEAT, HINGE, DOOR, KEY):
    touch(load, part)
save("tape_load", load, FINE, 0.8)

# Out, over, and in again.
turn = [0.0] * int(FINE * 1.65)
touch(turn, LATCH, -0.05)
touch(turn, SHELL, -0.12, 0.8)
touch(turn, SEAT, -0.13, 0.6)
touch(turn, SHELL, 0.42)
touch(turn, SEAT, 0.42)
touch(turn, DOOR, 0.03)
touch(turn, KEY[:3], 0.05)
save("tape_turn", turn, FINE, 0.8)

rewind = blank(2.5)
thunk(rewind, 0.0, 128, 0.9)
whirr(rewind, 0.03, 2.47, 0.55, 0.8, 1.9)
save("tape_rewind", rewind)

stop = blank(0.2)
thunk(stop, 0.0, 122, 1.0, decay=50)
save("tape_stop", stop)

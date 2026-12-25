"""Writes the sounds of the cassette deck: tape_load, tape_turn, tape_rewind and tape_stop. Standard library only."""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 22050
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


def save(name, out):
    peak = max(abs(v) for v in out)
    k = 0.5 / peak
    fade = int(RATE * 0.01)
    data = [int(v * k * min(1.0, (len(out) - i) / fade) * 32767) for i, v in enumerate(out)]
    with wave.open(str(Path(__file__).with_name(f"{name}.wav")), "wb") as w:
        w.setparams((1, 2, RATE, 0, "NONE", ""))
        w.writeframes(struct.pack(f"<{len(data)}h", *data))


# The moments match the picture in lib/screens/deck_view.dart.
load = blank(1.42)
slide(load, 0.05, 0.62, 0.5)
thunk(load, 0.66, 150, 0.8)
thunk(load, 0.96, 230, 0.55, decay=90)
thunk(load, 1.14, 118, 1.0, decay=50)
whirr(load, 1.17, 0.24, 0.10, 0.4, 1.0)
save("tape_load", load)

turn = blank(1.62)
thunk(turn, 0.0, 190, 0.8)
slide(turn, 0.06, 0.42, 0.4)
slide(turn, 0.64, 0.50, 0.5)
thunk(turn, 1.10, 150, 0.8)
thunk(turn, 1.36, 118, 1.0, decay=50)
whirr(turn, 1.39, 0.22, 0.10, 0.4, 1.0)
save("tape_turn", turn)

rewind = blank(2.5)
thunk(rewind, 0.0, 128, 0.9)
whirr(rewind, 0.03, 2.47, 0.55, 0.8, 1.9)
save("tape_rewind", rewind)

stop = blank(0.2)
thunk(stop, 0.0, 122, 1.0, decay=50)
save("tape_stop", stop)

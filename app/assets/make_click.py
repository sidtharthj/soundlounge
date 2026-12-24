"""Writes click.wav: a short, dry tick made of two damped tones and a little noise. Standard library only."""
import math
import random
import struct
import wave
from pathlib import Path

RATE, SECONDS = 44100, 0.022
random.seed(4)
out, noise = [], 0.0
for i in range(int(RATE * SECONDS)):
    t = i / RATE
    noise = 0.55 * noise + 0.45 * random.uniform(-1, 1)
    v = (0.55 * math.sin(2 * math.pi * 2350 * t) * math.exp(-t * 420)
         + 0.40 * math.sin(2 * math.pi * 910 * t) * math.exp(-t * 260)
         + 0.35 * noise * math.exp(-t * 1500))
    fade = min(1.0, (SECONDS - t) / 0.004)
    out.append(int(max(-1, min(1, v * fade * 0.42)) * 32767))
with wave.open(str(Path(__file__).with_name("click.wav")), "wb") as w:
    w.setparams((1, 2, RATE, 0, "NONE", ""))
    w.writeframes(struct.pack(f"<{len(out)}h", *out))

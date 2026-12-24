"""Draws PocketDigits.ttf: tabular digits plus B and T, made to sit beside Pixelify Sans.

In Pixelify Sans a 5 looks like an S and a B like a 6. These shapes are our own. Needs fonttools.
"""
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

GLYPHS = {
    "0": ".###. #...# #...# #...# #...# #...# .###.",
    "1": "..#.. .##.. #.#.. ..#.. ..#.. ..#.. #####",
    "2": ".###. #...# ....# ...#. ..#.. .#... #####",
    "3": "####. ....# ....# .###. ....# ....# ####.",
    "4": "#..#. #..#. #..#. ##### ...#. ...#. ...#.",
    "5": "##### #.... #.... ####. ....# ....# ####.",
    "6": ".###. #.... #.... ####. #...# #...# .###.",
    "7": "##### ....# ....# ...#. ..#.. ..#.. ..#..",
    "8": ".###. #...# #...# .###. #...# #...# .###.",
    "9": ".###. #...# #...# .#### ....# ....# .###.",
    "B": "####. #...# #...# ####. #...# #...# ####.",
    "T": "##### ..#.. ..#.. ..#.. ..#.. ..#.. ..#..",
}
CELL, LEFT, BASE, WEIGHT, ADVANCE = 92, 66, -4, 9, 592


def draw(rows):
    pen = TTGlyphPen(None)
    if rows:
        cells = {(x, y) for y, row in enumerate(rows) for x, c in enumerate(row) if c == "#"}
        # Horizontal and vertical runs, thickened a little; overlaps are filled as one shape.
        runs = [(x, y, 1, 1) for x, y in cells]
        runs += [(x, y, 2, 1) for x, y in cells if (x + 1, y) in cells]
        runs += [(x, y, 1, 2) for x, y in cells if (x, y + 1) in cells]
        for x, y, w, h in sorted(runs):
            x0, x1 = LEFT + x * CELL - WEIGHT, LEFT + (x + w) * CELL + WEIGHT
            y1, y0 = BASE + (7 - y) * CELL + WEIGHT, BASE + (7 - y - h) * CELL - WEIGHT
            pen.moveTo((x0, y0))
            pen.lineTo((x0, y1))
            pen.lineTo((x1, y1))
            pen.lineTo((x1, y0))
            pen.closePath()
    return pen.glyph()


names = {c: f"uni{ord(c):04X}" for c in GLYPHS}
fb = FontBuilder(1000, isTTF=True)
fb.setupGlyphOrder([".notdef", *names.values()])
fb.setupCharacterMap({ord(c): n for c, n in names.items()})
fb.setupGlyf({".notdef": draw(None), **{names[c]: draw(g.split()) for c, g in GLYPHS.items()}})
fb.setupHorizontalMetrics({n: (ADVANCE, LEFT - WEIGHT) for n in [".notdef", *names.values()]})
fb.setupHorizontalHeader(ascent=920, descent=-280)
fb.setupNameTable({"familyName": "Pocket Digits", "styleName": "Regular"})
fb.setupOS2(sTypoAscender=920, sTypoDescender=-280, sTypoLineGap=0, usWinAscent=922, usWinDescent=289, sCapHeight=644, sxHeight=450)
fb.setupPost()
fb.save(Path(__file__).with_name("PocketDigits.ttf"))

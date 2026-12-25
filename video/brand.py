#!/usr/bin/env python3
"""The same pixel grid and custom letterforms drive the SVG and film lockup."""
import argparse
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BAYER = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
W, H = 64, 86
RED, WHITE, BLACK = "#E51A31", "#FFFFFF", "#000000"

# Outlines in a 458 × 144 em box. The cuts in C and O continue the
# 45-degree chamfers. Keeping outlines here avoids distributing any fonts.
GLYPHS = [
    [(0, 25), (25, 0), (93, 0), (113, 20), (113, 56), (72, 56), (72, 36),
     (68, 32), (47, 32), (42, 37), (42, 107), (47, 112), (68, 112), (72, 108),
     (72, 88), (113, 88), (113, 119), (88, 144), (20, 144), (0, 124)],
    [(125, 0), (168, 0), (168, 109), (221, 109), (221, 144), (125, 144)],
    [(229, 25), (254, 0), (325, 0), (345, 20), (345, 119), (320, 144), (249, 144), (229, 124)],
    [(271, 37), (276, 32), (299, 32), (303, 36), (303, 107), (298, 112), (275, 112), (271, 108)],
    [(354, 0), (466, 0), (466, 35), (431, 35), (431, 144), (389, 144), (389, 35), (354, 35)],
]
WORD_W, WORD_H = 466, 144


def droplet(x, y):
    """Threshold a sculpted droplet at four ordered dither phases."""
    t, u = (y+.5)/H, (x+.5-W/2)/(W/2)
    if t < .635:
        v = t/.635
        radius = .019+.976*(v*v*(3-2*v)*.62+v*.38)
    else:
        radius = .995*math.sqrt(max(0, 1-((t-.635)/.365)**2))
    if abs(u) >= radius:
        return 0
    d = (BAYER[y % 4][x % 4]+.5)/16
    normalized = u/radius
    shade = .92-.37*normalized-.69*max(0, (t-.59)/.41)
    depth = math.hypot((u-.39)/.67, (t-.715)/.255)
    shade -= .4*max(0, 1-depth)
    specular = math.hypot((u+.42+(t-.45)*.92)/.10, (t-.47)/.143)
    if specular < .82 or (specular < 1.5 and d < (1.5-specular)*.9):
        return 2
    if .68 < t < .94 and .76 < normalized < .88 and d < .48:
        return 1
    if .979 < abs(normalized) or t > .976:
        return 1
    return int(d < shade)


def spans():
    for y in range(H):
        x = 0
        while x < W:
            color = droplet(x, y)
            start = x
            while x < W and droplet(x, y) == color:
                x += 1
            if color:
                yield start, y, x-start, color


def logo():
    pix = list(spans())
    grid = []
    for color, code in enumerate([RED, WHITE], 1):
        path = "".join(f"M{x} {y}h{length}v1H{x}z" for x, y, length, c in pix if c == color)
        grid.append(f'    <path fill="{code}" d="{path}"/>')
    letters = "".join("M"+" ".join(f"{x} {y}" for x, y in path)+"Z" for path in GLYPHS)
    return "\n".join([
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 720 232" role="img" aria-labelledby="title">',
        '  <title id="title">clot</title>',
        f'  <path fill="{BLACK}" d="M0 0H720V232H0Z"/>',
        '  <g transform="translate(40 30) scale(2)" shape-rendering="crispEdges">',
        *grid,
        '  </g>',
        f'  <path fill="{WHITE}" fill-rule="evenodd" transform="translate(211 44) skewX(-5)" d="{letters}"/>',
        '</svg>', ''
    ])


def header():
    fmt = lambda v: "{"+",".join(str(x) for x in v)+"}"
    return "\n".join([
        "// Generated geometry. Regenerate with video/brand.py.",
        f"enum {{ DropWidth={W}, DropHeight={H}, MarkWidth={WORD_W}, MarkHeight={WORD_H} }};",
        "static const unsigned char DropRuns[][4]={"+",".join(map(fmt, spans()))+"};",
        "static const int LetterCount[]={"+",".join(str(len(g)) for g in GLYPHS)+"};",
        "static const short LetterPoints[][2]={"+",".join(fmt(p) for g in GLYPHS for p in g)+"};",
        ""
    ])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--header", type=Path)
    parser.add_argument("--svg", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.header:
        args.header.write_text(header())
    if args.svg:
        args.svg.write_text(logo())
    if args.check:
        assert (ROOT/"assets/clot-logo.svg").read_text() == logo()

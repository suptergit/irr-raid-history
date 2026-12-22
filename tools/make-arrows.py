#!/usr/bin/env python3
"""Draws the trend arrows (up, down and flat) as white PNGs (0.25.0).

The game's font has no triangle glyphs (they showed as a box with a question
mark), so the mod tints these images instead.

Run from IRR-Raid-History/:  python3 tools/make-arrows.py
Needs Pillow.
"""
from PIL import Image, ImageDraw

OUT = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/images"
SIZE, SCALE = 32, 4  # pixels, supersampling for smooth edges

for name, points in (("arrow_up", [(16, 5), (29, 27), (3, 27)]),
                     ("arrow_down", [(3, 5), (29, 5), (16, 27)]),
                     ("arrow_flat", [(4, 13), (28, 13), (28, 19), (4, 19)])):  # near the average (0.25.2)
    big = Image.new("RGBA", (SIZE * SCALE, SIZE * SCALE), (255, 255, 255, 0))
    ImageDraw.Draw(big).polygon([(x * SCALE, y * SCALE) for x, y in points], fill=(255, 255, 255, 255))
    big.resize((SIZE, SIZE), Image.LANCZOS).save(f"{OUT}/{name}.png")
    print(f"{OUT}/{name}.png")

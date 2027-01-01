#!/usr/bin/env python3
"""Draws the laser dot of the raid map's timeline (0.37.8): a full red
core in a glow that fades out to the edge (0.39.2: no pale middle, it was lost
on the pale line).

Run from IRR-Raid-History/:  python3 tools/make-laser.py
Needs Pillow.
"""
from PIL import Image

OUT = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/images/laser.png"
SIZE = 24  # drawn at 12 x 12

image = Image.new("RGBA", (SIZE, SIZE))
middle = (SIZE - 1) / 2
for x in range(SIZE):
    for y in range(SIZE):
        r = (((x - middle) ** 2 + (y - middle) ** 2) ** 0.5) / (SIZE / 2)  # 0 in the middle, 1 at the edge
        alpha = 1 if r <= 0.55 else max(0, (1 - r) / 0.45) ** 1.3
        core = max(0, 1 - r / 0.25)  # a little lighter only in the very middle
        image.putpixel((x, y), (255, round(12 + 70 * core), round(12 + 70 * core), round(255 * alpha)))
image.save(OUT)
print(OUT)

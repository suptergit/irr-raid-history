#!/usr/bin/env python3
"""Draws the player's arrow of the raid map (0.50.16).

The game's own (T_IRR_GCPS_PlayerIcon) is cyan in the texture, so it cannot be
tinted in a player's colour. The same shape in white with its black outline.

Run from IRR-Raid-History/:  python3 tools/make-player.py
Needs Pillow.
"""
from PIL import Image, ImageDraw

OUT = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/images/player.png"
SIZE, SCALE = 64, 4

big = Image.new("RGBA", (SIZE * SCALE, SIZE * SCALE), (0, 0, 0, 0))
draw = ImageDraw.Draw(big)
for points, color in (([(32, 1), (58, 63), (32, 50), (6, 63)], (0, 0, 0, 255)),
                      ([(32, 14), (49, 53), (32, 44), (15, 53)], (255, 255, 255, 255))):
    draw.polygon([(x * SCALE, y * SCALE) for x, y in points], fill=color)
big.resize((SIZE, SIZE), Image.LANCZOS).save(OUT)
print(OUT)

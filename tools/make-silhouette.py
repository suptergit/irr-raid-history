#!/usr/bin/env python3
"""Draws the soldier silhouette of the body maps as white PNGs, one per zone.

The mod tints each image like the old boxes. All images share one frame of
200 x 400 units (front view: the soldier's right side is on the left), so
they are drawn on top of each other at the same place.

Run from IRR-Raid-History/:  python3 tools/make-silhouette.py
Needs rsvg-convert and Pillow.
"""
import os
import subprocess
import sys

OUT = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/images"
W, H, PIXELS = 200, 400, 2   # frame units, pixels per unit

HEAD = ("M100 10 C86 10 79 20 79 33 L79 37 L83 38 C83 49 88 57 93 60 L93 73 L107 73 L107 60 "
        "C112 57 117 49 117 38 L121 37 L121 33 C121 20 114 10 100 10 Z")
THORAX = ("M93 72 C85 74 73 76 66 82 C62 86 61 92 62 98 L65 150 L135 150 L138 98 C139 92 138 86 134 82 "
          "C127 76 115 74 107 72 Z")
STOMACH = "M65 150 L135 150 C134 162 133 172 134 182 L137 196 L63 196 L66 182 C67 172 66 162 65 150 Z"
# Arm shortened in 0.26.1, 22 % from the shoulder (y 82): with a figure of
# 372 units (head 10, soles 382) the elbow now sits at the waist (149, 37 %),
# the wrist at the crotch (204, 52 %) and the fingertips at mid-thigh
# (238, 61 %), as on a real person; before they nearly reached the knee.
ARM = ("M64 82 C55 84 51 91 51 101 L47 149 C45 166 41 183 38 204 L52 208 C55 187 60 168 63 151 "
       "L67 112 C68 105 68 99 67 94 Z")
HAND = "M38 204 C33 212 31 224 35 232 C39 239 46 239 50 232 C54 224 54 214 52 208 Z"
LEG = ("M63 196 L100 196 L100 212 C98 215 97 220 96 226 L92 300 C91 316 91 332 92 350 L92 362 "
       "L74 362 L73 350 C70 330 68 312 68 296 L64 232 C62 218 62 206 63 196 Z")
FOOT = "M74 362 L92 362 L94 375 C94 380 92 382 88 382 L66 382 C61 382 60 377 64 374 L73 368 Z"
GEAR = ("M79 36 L121 36 M95 13 L105 13 L105 20 L95 20 Z M73 90 L127 90 L129 146 L71 146 Z "
        "M78 90 L85 75 M122 90 L115 75 M78 120 L91 120 L91 142 L78 142 Z "
        "M93.5 120 L106.5 120 L106.5 142 L93.5 142 Z M109 120 L122 120 L122 142 L109 142 Z "
        "M63 190 L137 190 M95 187 L105 187 L105 193 L95 193 Z")
KNEE = "M71 280 Q81 276 92 280 L91 297 Q81 300 71 297 Z"
MIRROR = 'transform="translate(200 0) scale(-1 1)"'

# zone -> list of (path, mirrored), from the bottom up: a zone gives way to
# every zone after it where they overlap (the arms lie on the thorax)
ZONES = {
    "Stomach": [(STOMACH, False)],
    "Head": [(HEAD, False)],
    "Thorax": [(THORAX, False)],
    "RightLeg": [(LEG, False)],
    "LeftLeg": [(LEG, True)],
    "RightFoot": [(FOOT, False)],
    "LeftFoot": [(FOOT, True)],
    "RightArm": [(ARM, False), (HAND, False)],
    "LeftArm": [(ARM, True), (HAND, True)],
}
GAP = 2.4      # dark line between neighbouring zones (half of it on each zone)
OUTLINE = 4.0  # outer contour


def shapes(parts, attributes):
    return "".join(f'<path d="{d}" {MIRROR if mirrored else ""} {attributes}/>' for d, mirrored in parts)


def every_part():
    return [part for parts in ZONES.values() for part in parts]


def svg(body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W * PIXELS}" height="{H * PIXELS}" '
            f'viewBox="0 0 {W} {H}">{body}</svg>')


def images():
    white = 'fill="white"'
    yield "outline", svg(shapes(every_part(), f'{white} stroke="white" stroke-width="{OUTLINE}" stroke-linejoin="round"'))
    yield "base", svg(shapes(every_part(), white))
    names = list(ZONES)
    for index, zone in enumerate(names):
        parts = ZONES[zone]
        above = [part for later in names[index + 1:] for part in ZONES[later]]
        # the zone minus a band along its border and minus the zones above it:
        # the base shows through as the gap
        band = f'stroke="black" stroke-width="{GAP}" stroke-linejoin="round"'
        mask = (f'<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="{W}" height="{H}">'
                + shapes(parts, white)
                + shapes(parts, f'fill="none" {band}')
                + shapes(above, f'fill="black" {band}')
                + '</mask>')
        yield "zone_" + zone, svg(mask + f'<rect width="{W}" height="{H}" fill="white" mask="url(#m)"/>')
    gear = f'fill="none" stroke="white" stroke-width="1.1" stroke-linejoin="round"'
    yield "gear", svg(f'<path d="{GEAR}" {gear}/><path d="{KNEE}" {gear}/><path d="{KNEE}" {MIRROR} {gear}/>')


def frame(zone_png, target):
    """The frame of a zone follows what is visible of it (0.21.1): the thorax
    gives way to the arms, so a frame of its whole shape ran over the arm."""
    from PIL import Image, ImageFilter
    alpha = Image.open(zone_png).convert("RGBA").split()[3].point(lambda v: 255 if v > 96 else 0)
    outer = alpha.filter(ImageFilter.MaxFilter(OUTSIDE))
    inner = alpha.filter(ImageFilter.MinFilter(INSIDE))
    ring = Image.frombytes("L", alpha.size, bytes(max(0, a - b) for a, b in zip(outer.tobytes(), inner.tobytes())))
    out = Image.new("RGBA", alpha.size, (255, 255, 255, 0))
    out.putalpha(ring.filter(ImageFilter.GaussianBlur(0.6)))
    out.save(target)


OUTSIDE, INSIDE = 7, 5   # pixels of the frame outside and inside the zone's edge (filter sizes)


def main():
    os.makedirs(OUT, exist_ok=True)
    count = 0
    for name, source in images():
        target = os.path.join(OUT, name + ".png")
        subprocess.run(["rsvg-convert", "-o", target], input=source.encode(), check=True)
        count += 1
        if name.startswith("zone_"):
            frame(target, os.path.join(OUT, "fatal_" + name[5:] + ".png"))
            count += 1
    print(f"{count} images in {OUT}")


if __name__ == "__main__":
    sys.exit(main())

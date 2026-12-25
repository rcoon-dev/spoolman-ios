#!/usr/bin/env python3
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# Draws the placeholder app icon (an original filament spool, not Spoolman's logo):
#   python3 scripts/make-icon.py Spoolman/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import sys
from PIL import Image, ImageDraw

S = 1024
SS = 4  # supersample
W = S * SS
img = Image.new("RGB", (W, W), (24, 22, 21))
d = ImageDraw.Draw(img)
c = W // 2

def circle(r, fill=None, outline=None, width=0):
    d.ellipse((c - r, c - r, c + r, c + r), fill=fill, outline=outline, width=width)

u = W / 1024
# Spool flange
circle(int(400 * u), fill=(58, 54, 52))
# Filament windings: concentric rings in warm orange shades
shades = [(190, 104, 47), (212, 122, 59), (178, 97, 44), (224, 153, 106), (190, 104, 47), (155, 85, 38)]
r = 360
for i in range(18):
    col = shades[i % len(shades)]
    circle(int(r * u), fill=col)
    r -= 9
# Inner hub
circle(int(190 * u), fill=(58, 54, 52))
circle(int(150 * u), fill=(36, 33, 32))
circle(int(70 * u), fill=(24, 22, 21))
# Three hub spokes holes
import math
for k in range(3):
    a = math.radians(90 + k * 120)
    x, y = c + math.cos(a) * 110 * u, c - math.sin(a) * 110 * u
    rr = 26 * u
    d.ellipse((x - rr, y - rr, x + rr, y + rr), fill=(58, 54, 52))
# Loose filament tail
d.line([(c + 330 * u, c - 120 * u), (c + 400 * u, c - 260 * u), (c + 410 * u, c - 380 * u)],
       fill=(224, 153, 106), width=int(28 * u), joint="curve")
img = img.resize((S, S), Image.LANCZOS)
img.save(sys.argv[1])

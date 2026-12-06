#!/usr/bin/env python3
"""Draws the Hostdeck icon (a deck of three hosts with status lights) and writes
AppIcon.iconset/ plus icon-1024.png. Needs Pillow."""
import os
from PIL import Image, ImageDraw, ImageFilter

S = 2048  # drawn at 2x, scaled down at the end
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
inset = int(S * 100 / 1024)
side = S - 2 * inset

# Dark tile with a soft lime-to-cyan glow at the top.
tile = Image.new("RGB", (side, side))
px = tile.load()
top, bottom = (24, 26, 34), (9, 10, 14)
for y in range(side):
    k = y / (side - 1)
    row = tuple(int(top[i] + (bottom[i] - top[i]) * k) for i in range(3))
    for x in range(side):
        px[x, y] = row
glow = Image.new("L", (side, side), 0)
ImageDraw.Draw(glow).ellipse((-side * 0.1, -side * 0.55, side * 1.1, side * 0.45), fill=120)
glow = glow.filter(ImageFilter.GaussianBlur(side * 0.16))
tile = Image.composite(Image.new("RGB", (side, side), (92, 225, 255)), tile, glow).convert("RGBA")

u = side / 100
lime = (184, 255, 92, 255)
cyan = (92, 225, 255, 255)
d = ImageDraw.Draw(tile)

# Three stacked hosts, back to front, each a little wider.
rows = [(29, 0.55, 18), (47, 0.78, 21), (65, 1.0, 24)]
for i, (y, alpha, half) in enumerate(rows):
    a = int(255 * alpha)
    x0, x1 = 50 - half, 50 + half
    layer = Image.new("RGBA", tile.size, (0, 0, 0, 0))
    ld = ImageDraw.Draw(layer)
    ld.rounded_rectangle((x0 * u, y * u, x1 * u, (y + 13) * u), radius=3.6 * u,
                         fill=(34, 38, 50, a), outline=(255, 255, 255, int(a * 0.85)), width=int(1.9 * u))
    # status light + two slots
    c = lime if i == 2 else cyan
    ld.ellipse(((x0 + 4.2) * u, (y + 4.6) * u, (x0 + 8.2) * u, (y + 8.6) * u), fill=c[:3] + (a,))
    for k in range(2):
        sx = x1 - 6 - k * 6.5
        ld.rounded_rectangle(((sx - 4.5) * u, (y + 5.6) * u, sx * u, (y + 7.6) * u), radius=1 * u,
                             fill=(255, 255, 255, int(a * 0.55)))
    tile.alpha_composite(layer)

# Glow under the front light.
halo = Image.new("RGBA", tile.size, (0, 0, 0, 0))
ImageDraw.Draw(halo).ellipse((26.7 * u, 66.1 * u, 37.7 * u, 77.1 * u), fill=lime[:3] + (150,))
tile.alpha_composite(halo.filter(ImageFilter.GaussianBlur(2.5 * u)))

mask = Image.new("L", (side, side), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, side - 1, side - 1), radius=int(side * 0.225), fill=255)
tile.putalpha(mask)
img.alpha_composite(tile, (inset, inset))
base = img.resize((1024, 1024), Image.LANCZOS)

os.makedirs("AppIcon.iconset", exist_ok=True)
for size in (16, 32, 128, 256, 512):
    base.resize((size, size), Image.LANCZOS).save(f"AppIcon.iconset/icon_{size}x{size}.png")
    base.resize((size * 2, size * 2), Image.LANCZOS).save(f"AppIcon.iconset/icon_{size}x{size}@2x.png")
base.save("icon-1024.png")

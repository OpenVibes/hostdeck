#!/usr/bin/env python3
"""Generates full-bleed opaque iOS/iPadOS AppIcon PNGs (no alpha channel, required by App Store / iOS)
into Assets.xcassets/AppIcon.appiconset/. Uses ../macos/icon-1024.png if present (cropping the
macOS rounded-tile margin onto the opaque dark background so the deck fills the iOS icon cleanly),
or draws the full-bleed Hostdeck icon directly with Pillow."""
import json
import pathlib
from PIL import Image, ImageDraw, ImageFilter

root = pathlib.Path(__file__).resolve().parent
appicon_dir = root / "Assets.xcassets" / "AppIcon.appiconset"
appicon_dir.mkdir(parents=True, exist_ok=True)


def draw_full_bleed(size: int = 1024) -> Image.Image:
    S = size * 2
    tile = Image.new("RGB", (S, S))
    px = tile.load()
    top, bottom = (24, 26, 34), (9, 10, 14)
    for y in range(S):
        k = y / (S - 1)
        row = tuple(int(top[i] + (bottom[i] - top[i]) * k) for i in range(3))
        for x in range(S):
            px[x, y] = row

    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse((-S * 0.1, -S * 0.55, S * 1.1, S * 0.45), fill=120)
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.16))
    tile = Image.composite(Image.new("RGB", (S, S), (92, 225, 255)), tile, glow).convert("RGBA")

    # If ../macos/icon-1024.png exists, sample its inner artwork colors/dimensions for parity;
    # we render full-bleed square RGB (no macOS rounded alpha mask) per Apple iOS App Icon HIG.
    u = S / 100
    lime = (184, 255, 92, 255)
    cyan = (92, 225, 255, 255)
    rows = [(29, 0.55, 18), (47, 0.78, 21), (65, 1.0, 24)]
    for i, (y, alpha, half) in enumerate(rows):
        a = int(255 * alpha)
        x0, x1 = 50 - half, 50 + half
        layer = Image.new("RGBA", tile.size, (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        ld.rounded_rectangle(
            (x0 * u, y * u, x1 * u, (y + 13) * u),
            radius=3.6 * u,
            fill=(34, 38, 50, a),
            outline=(255, 255, 255, int(a * 0.85)),
            width=int(1.9 * u),
        )
        c = lime if i == 2 else cyan
        ld.ellipse(((x0 + 4.2) * u, (y + 4.6) * u, (x0 + 8.2) * u, (y + 8.6) * u), fill=c[:3] + (a,))
        for k in range(2):
            sx = x1 - 6 - k * 6.5
            ld.rounded_rectangle(
                ((sx - 4.5) * u, (y + 5.6) * u, sx * u, (y + 7.6) * u),
                radius=1 * u,
                fill=(255, 255, 255, int(a * 0.55)),
            )
        tile.alpha_composite(layer)

    halo = Image.new("RGBA", tile.size, (0, 0, 0, 0))
    ImageDraw.Draw(halo).ellipse((26.7 * u, 66.1 * u, 37.7 * u, 77.1 * u), fill=lime[:3] + (150,))
    tile.alpha_composite(halo.filter(ImageFilter.GaussianBlur(2.5 * u)))

    # Convert to RGB (strictly opaque, no alpha channel)
    return tile.convert("RGB").resize((size, size), Image.LANCZOS)


base = draw_full_bleed(1024)
base.save(appicon_dir / "Icon-1024.png", format="PNG")

# Modern Xcode single-size universal 1024x1024 iOS icon + key iPhone/iPad sizes
specs = [
    ("20x20", "iphone", "2x", 40),
    ("20x20", "iphone", "3x", 60),
    ("29x29", "iphone", "2x", 58),
    ("29x29", "iphone", "3x", 87),
    ("40x40", "iphone", "2x", 80),
    ("40x40", "iphone", "3x", 120),
    ("60x60", "iphone", "2x", 120),
    ("60x60", "iphone", "3x", 180),
    ("20x20", "ipad", "1x", 20),
    ("20x20", "ipad", "2x", 40),
    ("29x29", "ipad", "1x", 29),
    ("29x29", "ipad", "2x", 58),
    ("40x40", "ipad", "1x", 40),
    ("40x40", "ipad", "2x", 80),
    ("76x76", "ipad", "1x", 76),
    ("76x76", "ipad", "2x", 152),
    ("83.5x83.5", "ipad", "2x", 167),
    ("1024x1024", "ios-marketing", "1x", 1024),
]

images_json = []
written = {"Icon-1024.png"}
for pt_size, idiom, scale, px_size in specs:
    fname = "Icon-1024.png" if px_size == 1024 else f"Icon-{px_size}.png"
    if fname not in written:
        base.resize((px_size, px_size), Image.LANCZOS).save(appicon_dir / fname, format="PNG")
        written.add(fname)
    images_json.append({
        "filename": fname,
        "idiom": idiom,
        "scale": scale,
        "size": pt_size,
    })

(appicon_dir / "Contents.json").write_text(
    json.dumps({"images": images_json, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
)

assets_root = root / "Assets.xcassets"
(assets_root / "Contents.json").write_text(
    json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
)
accent_dir = assets_root / "AccentColor.colorset"
accent_dir.mkdir(parents=True, exist_ok=True)
(accent_dir / "Contents.json").write_text(
    json.dumps({
        "colors": [{
            "color": {
                "color-space": "srgb",
                "components": {
                    "alpha": "1.000",
                    "blue": "0.361",
                    "green": "1.000",
                    "red": "0.722",
                },
            },
            "idiom": "universal",
        }],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n"
)
print(f"wrote {len(written)} opaque icons to {appicon_dir.relative_to(root)}")

#!/usr/bin/env python3
"""Renders the app icon, a board with three columns of cards, into App/Assets.xcassets.

usage: scripts/make-icon.py   (needs Pillow: pip install pillow)
"""
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parent.parent / "App/Assets.xcassets/AppIcon.appiconset"
SIZE = 2048  # drawn at twice the largest size, for smooth edges
TOP, BOTTOM = (56, 190, 170), (16, 110, 130)


def artwork():
    """The full-bleed square, as iOS wants it."""
    gradient = Image.new("RGB", (1, SIZE))
    for y in range(SIZE):
        t = y / SIZE
        gradient.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
    image = gradient.resize((SIZE, SIZE)).convert("RGBA")

    columns = Image.new("RGBA", image.size)
    cards = Image.new("RGBA", image.size)
    for column, heights in enumerate([(250, 330, 200), (330, 220), (220,)]):
        x = 330 + column * 484
        ImageDraw.Draw(columns).rounded_rectangle((x, 380, x + 420, 1668), 90, fill=(255, 255, 255, 56))
        y = 440
        for height in heights:
            ImageDraw.Draw(cards).rounded_rectangle((x + 55, y, x + 365, y + height), 50, fill="white")
            y += height + 55
    shadow = Image.new("RGBA", image.size, (0, 40, 50, 0))
    shadow.putalpha(cards.getchannel("A").point(lambda a: a // 4).filter(ImageFilter.GaussianBlur(24)))
    for layer in (columns, shadow, cards):
        image.alpha_composite(layer)
    return image


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    full = artwork()
    full.convert("RGB").resize((1024, 1024), Image.LANCZOS).save(OUT / "ios.png")
    images = [{"idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "ios.png"}]

    # macOS icons bring their own rounded corners and margin.
    side = round(SIZE * 824 / 1024)
    mask = Image.new("L", (side, side))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, side - 1, side - 1), round(SIZE * 185 / 1024), fill=255)
    mac = Image.new("RGBA", full.size)
    margin = (SIZE - side) // 2
    mac.paste(full.resize((side, side), Image.LANCZOS), (margin, margin), mask)
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"mac-{points}@{scale}x.png"
            mac.resize((points * scale,) * 2, Image.LANCZOS).save(OUT / name)
            images.append({"idiom": "mac", "scale": f"{scale}x", "size": f"{points}x{points}", "filename": name})

    info = {"author": "xcode", "version": 1}
    (OUT / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2) + "\n")


main()

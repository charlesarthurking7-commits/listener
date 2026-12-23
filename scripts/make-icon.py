#!/usr/bin/env python3
"""Draw Listener's app icon: App/AppIcon.icns, and docs/images/icon.png for the README.

The icon is a call as the app draws one: the user's side above the line in the accent,
the other side below it. Each size is drawn on its own pixel grid, so the bars stay sharp
rather than blurring into grey.

    python3 scripts/make-icon.py

Needs Pillow (pip install pillow).
"""

import io
import math
import pathlib
import struct

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOP, BOTTOM, ACCENT, WHITE = (30, 34, 39), (9, 10, 12), (53, 198, 222), (236, 238, 241)

# Per pixel size, in that size's pixels: a bar's width, the space between two, the space
# between the sides, then how far each bar reaches up and down. From 128 px up the 128 px
# drawing is scaled, so every edge stays on a pixel.
DRAWINGS = {
    16: (1, 1, 1, (2, 4, 2, 3, 1), (1, 2, 4, 2, 2)),
    32: (2, 1, 1, (3, 6, 8, 4, 6, 2), (2, 3, 5, 7, 4, 3)),
    64: (3, 2, 2, (5, 10, 16, 8, 13, 6, 3), (3, 6, 9, 14, 7, 11, 5)),
    128: (6, 4, 4, (11, 22, 34, 17, 28, 13, 7), (7, 13, 19, 30, 15, 24, 10)),
}

# The type of each size in an .icns file, one entry for each scale it is used at.
TYPES = [
    ("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256), ("ic08", 256),
    ("ic14", 512), ("ic09", 512), ("ic10", 1024),
]  # fmt: skip


def squircle(size):
    """Apple's macOS icon body: a superellipse (n = 5) of 824 in 1024, as a mask."""
    scale = 4096 // size
    mask = Image.new("L", (4096, 4096))
    points = []
    for step in range(1440):
        c, s = math.cos(math.tau * step / 1440), math.sin(math.tau * step / 1440)
        points.append((2048 + 1648 * math.copysign(abs(c) ** 0.4, c), 2048 + 1648 * math.copysign(abs(s) ** 0.4, s)))
    ImageDraw.Draw(mask).polygon(points, fill=255)
    return mask.reduce(scale)


def body(size):
    """The dark tile, lit from above, with its shadow."""
    mask = squircle(size)
    icon = Image.new("RGBA", (size, size))
    shadow = ImageChops.offset(mask, 0, round(size * 0.01)).filter(ImageFilter.GaussianBlur(size * 0.014))
    icon.paste((0, 0, 0, 255), mask=shadow.point(lambda value: value * 0.35))
    shade = Image.linear_gradient("L").resize((size, size))
    icon.paste(Image.composite(Image.new("RGB", icon.size, BOTTOM), Image.new("RGB", icon.size, TOP), shade), mask=mask)
    if size >= 64:
        inner = ImageChops.offset(mask, 0, max(1, size // 256))
        icon.paste((255, 255, 255, 255), mask=ImageChops.subtract(mask, inner).point(lambda value: value * 0.22))
    return icon


def drawing(size):
    grid = min(size, 128)
    unit = size // grid
    bar, space, split, up, down = DRAWINGS[grid]
    left = (grid - len(up) * (bar + space) + space) // 2
    middle = (grid - split - max(down) + max(up)) // 2
    icon = body(size)
    # Round ends are drawn large and scaled down to be smooth.
    scale = 4 if size >= 64 else 1
    marks = Image.new("RGBA", (size * scale, size * scale))
    draw = ImageDraw.Draw(marks)
    for index, (above, below) in enumerate(zip(up, down)):
        x = left + index * (bar + space)
        for top, height, color in ((middle - above, above, ACCENT), (middle + split, below, WHITE)):
            box = [x, top, x + bar, top + height]
            box = [value * unit * scale - (1 if edge > 1 else 0) for edge, value in enumerate(box)]
            draw.rounded_rectangle(box, radius=bar * unit * scale // 2 if size >= 64 else 0, fill=color)
    icon.alpha_composite(marks.reduce(scale) if scale > 1 else marks)
    return icon


def png(size):
    data = io.BytesIO()
    drawing(size).save(data, "PNG", optimize=True)
    return data.getvalue()


def main():
    images = {size: png(size) for size in {size for _, size in TYPES}}
    entries = b"".join(
        kind.encode() + struct.pack(">I", len(images[size]) + 8) + images[size] for kind, size in TYPES
    )
    (ROOT / "App/AppIcon.icns").write_bytes(b"icns" + struct.pack(">I", len(entries) + 8) + entries)
    (ROOT / "docs/images/icon.png").write_bytes(images[256])
    print("Wrote App/AppIcon.icns and docs/images/icon.png")


if __name__ == "__main__":
    main()

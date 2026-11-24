#!/usr/bin/env python3
"""Draw Listener's app icon and build App/AppIcon.icns from it.

The icon is an L with a cursor waiting after it, white and one blue on ink. Each size is
drawn on its own pixel grid, so the strokes stay sharp rather than blurring into grey.
App/AppIcon.svg is the full-size drawing.

    python3 scripts/make-icon.py

Needs rsvg-convert (brew install librsvg) and iconutil, which comes with Xcode.
"""

import math
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
INK, WHITE, BLUE = "#0b0c11", "#f4f5f7", "#4d7cff"


def squircle():
    """Apple's macOS icon body: an 824 pt superellipse (n = 5) with a 100 pt margin."""
    points = []
    for step in range(720):
        angle = 2 * math.pi * step / 720
        c, s = math.cos(angle), math.sin(angle)
        x = 512 + 412 * math.copysign(abs(c) ** 0.4, c)
        y = 512 + 412 * math.copysign(abs(s) ** 0.4, s)
        points.append(f"{x:.2f},{y:.2f}")
    return "M" + " L".join(points) + " Z"


# Per pixel size, each measure in that size's pixels: the stroke, the L's height, its
# foot, the gap after it and the cursor's length. From 128 px up the 128 px drawing is
# scaled, so every edge stays on a pixel.
DRAWINGS = {
    16: (2, 7, 4, 1, 3),
    32: (3, 12, 7, 2, 6),
    64: (5, 25, 14, 4, 12),
    128: (10, 50, 28, 7, 24),
}


def drawing(size):
    grid = min(size, 128)
    stroke, height, foot, gap, cursor = DRAWINGS[grid]
    unit = 1024 / grid
    left = (grid - (foot + gap + cursor)) // 2
    top = (grid - height) // 2
    base = top + height - stroke
    bars = [
        (left, top, stroke, height, WHITE),
        (left, base, foot, stroke, WHITE),
        (left + foot + gap, base, cursor, stroke, BLUE),
    ]
    rects = "\n".join(
        f'    <rect x="{x * unit:g}" y="{y * unit:g}" width="{w * unit:g}" height="{h * unit:g}" fill="{fill}"/>'
        for x, y, w, h, fill in bars
    )
    body = squircle()
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <filter id="shadow" x="-10%" y="-10%" width="120%" height="125%">
      <feDropShadow dx="0" dy="10" stdDeviation="14" flood-color="#000000" flood-opacity="0.3"/>
    </filter>
  </defs>
  <path filter="url(#shadow)" fill="{INK}" d="{body}"/>
  <g shape-rendering="crispEdges">
{rects}
  </g>
  <path fill="none" stroke="#ffffff" stroke-opacity="0.1" stroke-width="3" d="{body}"/>
</svg>
"""


def render(svg, size, path):
    subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-o", str(path)], input=svg.encode(), check=True)


def main():
    (ROOT / "App/AppIcon.svg").write_text(drawing(1024))
    with tempfile.TemporaryDirectory() as temp:
        iconset = pathlib.Path(temp) / "AppIcon.iconset"
        iconset.mkdir()
        for points in (16, 32, 128, 256, 512):
            render(drawing(points), points, iconset / f"icon_{points}x{points}.png")
            render(drawing(points * 2), points * 2, iconset / f"icon_{points}x{points}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(ROOT / "App/AppIcon.icns")], check=True)
    print("Wrote App/AppIcon.svg and App/AppIcon.icns")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""HeartMap app icon generator.

Three 1024x1024 variants:
  - AppIcon         : full colour for light mode
  - AppIcon-Dark    : darker background for dark mode
  - AppIcon-Tinted  : pure greyscale for tinted mode

Design: a stylised heart formed from a perspective grid landscape, with the
peak coloured red and the base coloured deep blue — echoing the surface
visualisation inside the app.

iOS strips alpha for app icons, so we draw on RGB only (no RGBA).
"""

from PIL import Image, ImageDraw, ImageFilter
import math
import os

SIZE = 1024
OUT = os.path.join(os.path.dirname(__file__), "HeartMap", "Assets.xcassets", "AppIcon.appiconset")
os.makedirs(OUT, exist_ok=True)


def gradient(t, palette):
    """Lerp through a list of (stop, (r,g,b)) tuples."""
    t = max(0.0, min(1.0, t))
    for i in range(len(palette) - 1):
        s0, c0 = palette[i]
        s1, c1 = palette[i + 1]
        if s0 <= t <= s1:
            f = (t - s0) / max(1e-6, s1 - s0)
            return tuple(int(c0[k] * (1 - f) + c1[k] * f) for k in range(3))
    return palette[-1][1]


def draw_icon(filename, bg_top, bg_bottom, palette, tinted=False):
    img = Image.new("RGB", (SIZE, SIZE), bg_bottom)
    draw = ImageDraw.Draw(img)

    # Vertical background gradient.
    for y in range(SIZE):
        t = y / SIZE
        c = tuple(int(bg_top[k] * (1 - t) + bg_bottom[k] * t) for k in range(3))
        draw.line([(0, y), (SIZE, y)], fill=c)

    # Surface mesh — a heart-shaped Gaussian on a 24x24 grid, projected via
    # a tiny isometric matrix to look 3D.
    cells = 24
    cell = SIZE * 0.78 / cells
    origin_x = SIZE * 0.5
    origin_y = SIZE * 0.62

    # Iso projection: x' = (i - j) * cell * 0.866; y' = (i + j) * cell * 0.5 - h
    # Heights: heart-shaped peak at (0.5, 0.55), softer ridges around it.
    def height(u, v):
        # Centred coords [-1, 1]
        x = (u - 0.5) * 2.0
        y = (v - 0.5) * 2.0
        # Heart curve: r^2 = (x^2 + y^2 - 1)^3 - x^2 y^3 -> negative inside
        h_main = math.exp(-((x * 1.4) ** 2 + ((y - 0.15) * 1.6) ** 2) * 1.6)
        h_left = 0.7 * math.exp(-(((x + 0.45) * 2.4) ** 2 + ((y - 0.55) * 2.6) ** 2))
        h_right = 0.7 * math.exp(-(((x - 0.45) * 2.4) ** 2 + ((y - 0.55) * 2.6) ** 2))
        return max(h_main, h_left + h_right)

    # Pre-compute grid points and projected positions.
    grid = []
    for j in range(cells + 1):
        row = []
        for i in range(cells + 1):
            u = i / cells
            v = j / cells
            h = height(u, v)
            iso_x = origin_x + (i - j) * cell * 0.55
            iso_y = origin_y + (i + j) * cell * 0.30 - h * SIZE * 0.42
            row.append((iso_x, iso_y, h))
        grid.append(row)

    # Draw filled quads back to front (painter's algorithm).
    quads = []
    for j in range(cells):
        for i in range(cells):
            p00 = grid[j][i]
            p01 = grid[j][i + 1]
            p11 = grid[j + 1][i + 1]
            p10 = grid[j + 1][i]
            avg_h = (p00[2] + p01[2] + p11[2] + p10[2]) / 4.0
            depth = i + j  # back-to-front order
            quads.append((depth, avg_h, p00, p01, p11, p10))
    quads.sort(key=lambda q: q[0])

    for _, avg_h, p00, p01, p11, p10 in quads:
        c = gradient(avg_h, palette)
        if tinted:
            grey = int(0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2])
            c = (grey, grey, grey)
        draw.polygon([(p00[0], p00[1]), (p01[0], p01[1]),
                      (p11[0], p11[1]), (p10[0], p10[1])], fill=c)

    # Slight glow on the peaks.
    glow = img.filter(ImageFilter.GaussianBlur(radius=18))
    img = Image.blend(img, glow, 0.18)

    img.save(os.path.join(OUT, filename), "PNG")
    print(f"Wrote {filename}")


# Light mode: warm sky → coral background, full rainbow surface.
draw_icon(
    "AppIcon.png",
    bg_top=(20, 22, 50),
    bg_bottom=(8, 9, 22),
    palette=[
        (0.0, (40, 80, 200)),
        (0.25, (40, 200, 220)),
        (0.5, (120, 230, 120)),
        (0.75, (255, 220, 60)),
        (1.0, (255, 70, 90)),
    ],
)

# Dark mode: deeper background.
draw_icon(
    "AppIcon-Dark.png",
    bg_top=(8, 8, 18),
    bg_bottom=(2, 2, 8),
    palette=[
        (0.0, (30, 60, 160)),
        (0.25, (30, 160, 180)),
        (0.5, (90, 200, 100)),
        (0.75, (220, 190, 50)),
        (1.0, (230, 60, 80)),
    ],
)

# Tinted mode: greyscale.
draw_icon(
    "AppIcon-Tinted.png",
    bg_top=(20, 20, 20),
    bg_bottom=(0, 0, 0),
    palette=[
        (0.0, (40, 40, 40)),
        (0.5, (140, 140, 140)),
        (1.0, (250, 250, 250)),
    ],
    tinted=True,
)
print("Done.")

"""Generate the FieldCam app icon (1024x1024 PNG) using Pillow.

Run from the repository root:
    python Tools/generate_app_icon.py

The artwork is drawn procedurally at 2x and downsampled for clean edges.
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 2                     # supersampling
SIZE = 1024 * S           # working canvas
OUT = Path("FieldCam/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")


def sc(v: float) -> float:
    return v * S


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def vertical_gradient(size, top, middle, bottom):
    w, h = size
    img = Image.new("RGB", (1, h))
    px = img.load()
    for y in range(h):
        t = y / max(1, h - 1)
        if t < 0.55:
            c = lerp(top, middle, t / 0.55)
        else:
            c = lerp(middle, bottom, (t - 0.55) / 0.45)
        px[0, y] = c
    return img.resize((w, h))


def rounded_line(draw, p1, p2, width, fill):
    draw.line([p1, p2], fill=fill, width=width)
    r = width / 2
    for p in (p1, p2):
        draw.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=fill)


def main():
    W = H = SIZE
    canvas = vertical_gradient((W, H), (7, 16, 29), (14, 37, 59), (5, 10, 16)).convert("RGBA")

    # Subtle radial spotlight behind the aperture.
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([W * 0.18, H * 0.10, W * 0.82, H * 0.80], fill=(255, 167, 38, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(sc(130)))
    canvas = Image.alpha_composite(canvas, glow)

    # Faint technical grid and horizon ticks.
    grid = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gr = ImageDraw.Draw(grid)
    for i in range(1, 8):
        x = W * i / 8
        gr.line([(x, 0), (x, H)], fill=(120, 190, 220, 14), width=S)
        y = H * i / 8
        gr.line([(0, y), (W, y)], fill=(120, 190, 220, 14), width=S)
    canvas = Image.alpha_composite(canvas, grid)

    # Sun glow + disc.
    cx, cy = W / 2, H * 0.47
    sun = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sun)
    sun_r = sc(214)
    sd.ellipse([cx - sun_r * 1.42, cy - sun_r * 1.42, cx + sun_r * 1.42, cy + sun_r * 1.42], fill=(255, 150, 40, 85))
    sun = sun.filter(ImageFilter.GaussianBlur(sc(72)))
    canvas = Image.alpha_composite(canvas, sun)

    disc = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    dd = ImageDraw.Draw(disc)
    steps = 96
    for i in range(steps):
        t = i / (steps - 1)
        r = sun_r * (1 - t * 0.93)
        c = lerp((255, 211, 110), (255, 138, 31), t)
        dd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c + (255,))
    canvas = Image.alpha_composite(canvas, disc)

    # Distant ridges across the bottom, hiding the lower part of the sun.
    ridge_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ridge_layer)
    for base_y, amp, phase, color in [
        (H * 0.70, sc(74), 0.4, (15, 40, 58, 255)),
        (H * 0.775, sc(56), 2.1, (10, 27, 40, 255)),
        (H * 0.86, sc(44), 4.3, (6, 15, 24, 255)),
    ]:
        points = [(-W * 0.05, H * 1.1), (-W * 0.05, base_y)]
        x = -0.05
        while x <= 1.05:
            peak = 0.35 + 0.34 * math.sin(x * 6.3 + phase) + 0.22 * math.sin(x * 13.1 + phase * 1.8) + 0.12 * math.sin(x * 24.0 + phase * 0.6)
            points.append((x * W, base_y - amp * max(0.05, min(0.95, peak))))
            x += 0.02
        points.append((W * 1.05, H * 1.1))
        rd.polygon(points, fill=color)
    canvas = Image.alpha_composite(canvas, ridge_layer)

    # Compass bezel ticks around the aperture ring.
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od = ImageDraw.Draw(overlay)
    bezel_r = sc(352)
    for i in range(72):
        angle = math.radians(i * 5 - 90)
        outer = bezel_r
        inner = bezel_r - (sc(34) if i % 18 == 0 else (sc(22) if i % 6 == 0 else sc(13)))
        color = (255, 176, 32, 235) if i == 0 else ((255, 255, 255, 150) if i % 6 == 0 else (255, 255, 255, 70))
        width = sc(8) if i % 18 == 0 else (sc(5) if i % 6 == 0 else sc(3))
        p1 = (cx + math.cos(angle) * inner, cy + math.sin(angle) * inner)
        p2 = (cx + math.cos(angle) * outer, cy + math.sin(angle) * outer)
        rounded_line(od, p1, p2, width, color)
    # North pointer triangle.
    tip = (cx, cy - bezel_r - sc(28))
    left = (cx - sc(26), cy - bezel_r + sc(8))
    right = (cx + sc(26), cy - bezel_r + sc(8))
    od.polygon([tip, left, right], fill=(255, 176, 32, 255))

    # Viewfinder corner brackets.
    inset = sc(86)
    arm = sc(120)
    bw = sc(20)
    bracket_color = (79, 209, 197, 235)
    for (px, py, dx, dy) in [
        (inset, inset, 1, 1),
        (W - inset, inset, -1, 1),
        (inset, H - inset, 1, -1),
        (W - inset, H - inset, -1, -1),
    ]:
        rounded_line(od, (px + dx * arm, py), (px, py), bw, bracket_color)
        rounded_line(od, (px, py), (px, py + dy * arm), bw, bracket_color)
    canvas = Image.alpha_composite(canvas, overlay)

    # Camera aperture body.
    body = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bd = ImageDraw.Draw(body)
    outer_r = sc(288)
    bd.ellipse([cx - outer_r, cy - outer_r, cx + outer_r, cy + outer_r], fill=(6, 12, 20, 255))
    # Amber outer ring (drawn as layered circles for a subtle gradient).
    ring_w = sc(24)
    bd.ellipse([cx - outer_r - ring_w / 2, cy - outer_r - ring_w / 2, cx + outer_r + ring_w / 2, cy + outer_r + ring_w / 2], fill=(255, 176, 32, 255))
    mid_r = outer_r - ring_w
    bd.ellipse([cx - mid_r, cy - mid_r, cx + mid_r, cy + mid_r], fill=(8, 15, 24, 255))
    bd.ellipse([cx - mid_r + sc(8), cy - mid_r + sc(8), cx + mid_r - sc(8), cy + mid_r - sc(8)], outline=(255, 255, 255, 28), width=sc(4))
    canvas = Image.alpha_composite(canvas, body)

    # Aperture blades: six curved wedges outside a hexagonal opening. Each blade is
    # bounded by one hexagon side and the extensions of the two adjacent sides out
    # to the outer circle, giving the classic iris look without overlapping spikes.
    blades = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bl = ImageDraw.Draw(blades)
    opening_r = sc(96)
    blade_outer_r = mid_r - sc(26)
    verts = []
    for k in range(6):
        angle = math.radians(-90 + 60 * k)
        verts.append((cx + math.cos(angle) * opening_r, cy + math.sin(angle) * opening_r))
    blade_colors = [
        (28, 55, 80, 255), (21, 43, 64, 255), (34, 63, 88, 255),
        (25, 49, 72, 255), (31, 59, 84, 255), (19, 39, 59, 255),
    ]
    for i in range(6):
        v0 = verts[i]
        v1 = verts[(i + 1) % 6]
        # Direction of this hexagon side, pointing from vertex i to vertex i + 1.
        dx, dy = v1[0] - v0[0], v1[1] - v0[1]
        length = math.hypot(dx, dy)
        dx, dy = dx / length, dy / length
        # Extend the side beyond v1 until it reaches the outer circle.
        v1x, v1y = v1[0] - cx, v1[1] - cy
        dot = v1x * dx + v1y * dy
        reach = -dot + math.sqrt(max(0.0, dot * dot + blade_outer_r ** 2 - opening_r ** 2))
        c_outer = (cx + v1x + dx * reach, cy + v1y + dy * reach)
        # The previous side's outer endpoint is the other end of this blade's arc.
        prev0 = verts[(i - 1) % 6]
        pdx, pdy = v0[0] - prev0[0], v0[1] - prev0[1]
        plength = math.hypot(pdx, pdy)
        pdx, pdy = pdx / plength, pdy / plength
        v0x, v0y = v0[0] - cx, v0[1] - cy
        pdot = v0x * pdx + v0y * pdy
        preach = -pdot + math.sqrt(max(0.0, pdot * pdot + blade_outer_r ** 2 - opening_r ** 2))
        d_outer = (cx + v0x + pdx * preach, cy + v0y + pdy * preach)
        start_angle = math.atan2(c_outer[1] - cy, c_outer[0] - cx)
        end_angle = math.atan2(d_outer[1] - cy, d_outer[0] - cx)
        # Sweep 60 degrees clockwise from the side's forward extension to the previous one.
        while end_angle > start_angle:
            end_angle -= 2 * math.pi
        arc = []
        for step in range(15):
            t = step / 14.0
            angle = start_angle + (end_angle - start_angle) * t
            arc.append((cx + math.cos(angle) * blade_outer_r, cy + math.sin(angle) * blade_outer_r))
        pts = [v0, v1] + arc
        bl.polygon(pts, fill=blade_colors[i])
        # Seams, inner warm edge and outer rim.
        bl.line([v0, v1], fill=(255, 197, 100, 200), width=sc(5))
        bl.line([v1, c_outer], fill=(8, 17, 28, 185), width=sc(6))
        bl.line([d_outer, v0], fill=(8, 17, 28, 185), width=sc(6))
        bl.line([c_outer, d_outer], fill=(8, 17, 28, 190), width=sc(6))
        bl.line(arc, fill=(133, 214, 224, 72), width=sc(2))
    # Soft highlight over the blades.
    highlight = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    hd = ImageDraw.Draw(highlight)
    hd.ellipse([cx - mid_r * 0.85, cy - mid_r * 0.95, cx + mid_r * 0.35, cy - mid_r * 0.05], fill=(255, 255, 255, 22))
    highlight = highlight.filter(ImageFilter.GaussianBlur(sc(36)))
    blades = Image.alpha_composite(blades, highlight)
    canvas = Image.alpha_composite(canvas, blades)

    # Central amber pupil with a subtle highlight.
    pupil = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    pd = ImageDraw.Draw(pupil)
    pr = opening_r - sc(8)
    pd.ellipse([cx - pr, cy - pr, cx + pr, cy + pr], fill=(8, 14, 22, 255))
    for i in range(40):
        t = i / 39
        r = pr * (1 - t * 0.94)
        c = lerp((255, 214, 120), (255, 138, 31), t)
        pd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c + (255,))
    pd.ellipse([cx - pr * 0.36, cy - pr * 0.48, cx - pr * 0.02, cy - pr * 0.14], fill=(255, 255, 255, 110))
    canvas = Image.alpha_composite(canvas, pupil)

    # Soft vignette for depth.
    vignette = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    vd = ImageDraw.Draw(vignette)
    vd.rectangle([0, 0, W, H], outline=(0, 0, 0, 0))
    vd.ellipse([-W * 0.25, -H * 0.25, W * 1.25, H * 1.25], outline=(0, 0, 0, 130), width=sc(260))
    vignette = vignette.filter(ImageFilter.GaussianBlur(sc(130)))
    canvas = Image.alpha_composite(canvas, vignette)

    # Flatten and downsample.
    final = Image.new("RGB", (W, H), (5, 10, 16))
    final.paste(canvas, (0, 0), canvas)
    final = final.resize((1024, 1024), Image.LANCZOS)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    final.save(OUT, "PNG", optimize=True)
    print(f"Wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

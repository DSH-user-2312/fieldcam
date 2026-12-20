#!/usr/bin/env python3
"""Generate the deterministic simulated-camera demo media used by the repository.

Outputs (in DemoMedia/ by default):
  simulated-landscape-photo.jpg      1200 x 1600 simulated dusk-trail photo
  simulated-landscape-thumbnail.jpg  360 x 480 library thumbnail
  simulated-landscape-video.mp4      540 x 960, 4 s, 20 fps H.264 video

These files stand in for the in-app SimulatedSceneRenderer when running the
FieldCamCore CLI harness on a machine without iPhone hardware. The renderer in
the app draws the same kind of procedural scene (sky, sun, ridges, water, trail,
lantern, drone) with CoreGraphics.
"""
from __future__ import annotations

import argparse
import math
import shutil
import subprocess
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FFMPEG = Path(r"C:\Universal include\FFmpeg\bin\ffmpeg.exe")
FONT_DIR = Path(r"C:\Windows\Fonts")
SEED = 20261220


def clamp(value, lo, hi):
    return max(lo, min(hi, value))


def hex_rgb(text):
    text = text.lstrip('#')
    return tuple(int(text[i:i + 2], 16) for i in (0, 2, 4))


def load_font(names, size):
    for name in names:
        candidate = FONT_DIR / name
        if candidate.exists():
            try:
                return ImageFont.truetype(str(candidate), max(1, int(size)))
            except OSError:
                continue
    return ImageFont.load_default()


def vertical_gradient(width, height, stops):
    """stops: [(fraction, '#rrggbb'), ...], sorted by fraction, covering 0..1."""
    stops = sorted(stops)
    fractions = np.array([s[0] for s in stops], dtype=float)
    colours = np.array([hex_rgb(s[1]) for s in stops], dtype=float)
    positions = (np.arange(height, dtype=float) + 0.5) / height
    out = np.empty((height, 3), dtype=float)
    for channel in range(3):
        out[:, channel] = np.interp(positions, fractions, colours[:, channel])
    arr = np.repeat(out[:, None, :], width, axis=1)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").convert("RGBA")


def radial_glow(width, height, cx, cy, radius, colour, strength, exponent=2.0):
    ys, xs = np.mgrid[0:height, 0:width]
    dist = np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2)
    alpha = np.clip(1.0 - dist / radius, 0.0, 1.0) ** exponent * strength
    rgba = np.zeros((height, width, 4), dtype=np.uint8)
    rgba[..., 0], rgba[..., 1], rgba[..., 2] = colour
    rgba[..., 3] = np.clip(alpha * 255.0, 0, 255).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def make_ridge(width, height, base_fraction, peaks, seed, roughness=0.012, samples=280):
    """Return a list of (x, y) points for a mountain ridge silhouette.

    peaks: [(centre_fraction, half_width_fraction, height_fraction), ...].
    Each peak is a triangular tent; overlapping tents are combined with min().
    """
    rng = np.random.default_rng(seed)
    xs = np.linspace(0.0, width, samples)
    base_y = base_fraction * height
    ys = np.full(samples, base_y, dtype=float)
    for centre_fraction, half_width_fraction, height_fraction in peaks:
        centre = centre_fraction * width
        half = max(1.0, half_width_fraction * width)
        peak_y = base_y - height_fraction * height
        tent = peak_y + (base_y - peak_y) * np.clip(np.abs(xs - centre) / half, 0.0, 1.0)
        ys = np.minimum(ys, tent)
    # A little jaggedness so the silhouette does not look like perfect polygons.
    knots = np.linspace(0.0, width, 46)
    offsets = rng.normal(0.0, roughness * height, knots.size)
    ys += np.interp(xs, knots, offsets)
    return list(zip(xs.tolist(), ys.tolist()))


def ridge_layer(width, height, points, colour, bottom_alpha=255):
    layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    polygon = [(0, height)] + points + [(width, height)]
    draw.polygon(polygon, fill=colour)
    return layer


def trail_geometry(width, height):
    """Perspective trail from the foreground to the shoreline. Returns center/edges."""
    ts = np.linspace(0.0, 1.0, 48)
    ys = 0.805 * height + 0.195 * height * (ts ** 1.12)
    centres = 0.565 * width + 0.060 * width * (ts ** 1.55)
    halves = 0.004 * width + 0.175 * width * (ts ** 1.72)
    left = [(float(c - h), float(y)) for c, h, y in zip(centres, halves, ys)]
    right = [(float(c + h), float(y)) for c, h, y in zip(centres, halves, ys)]
    return ts, ys, centres, halves, left, right


def trail_center(ts, width, height):
    ys = 0.805 * height + 0.195 * height * (ts ** 1.12)
    centres = 0.565 * width + 0.060 * width * (ts ** 1.55)
    halves = 0.004 * width + 0.175 * width * (ts ** 1.72)
    return ys, centres, halves


class SceneRenderer:
    def __init__(self, width, height, seed=SEED, look="dusk"):
        self.w = width
        self.h = height
        self.seed = seed
        self.look = look
        self.s = height / 1600.0
        self.rng = np.random.default_rng(seed)
        self.sun = (0.615 * width, 0.575 * height)
        self.horizon = 0.638 * height
        self._fonts = None
        self.sky = self._make_sky()
        self.clouds = self._make_clouds()
        self.sun_glow = None
        self.ridges = self._make_ridges()
        self.water = self._make_water()
        self.ground = None
        self.vignette = self._make_vignette()

    # -- layers ---------------------------------------------------------------
    def _make_sky(self):
        if self.look == "bluehour":
            stops = [
                (0.00, '#03060F'), (0.18, '#071327'), (0.36, '#12264A'),
                (0.50, '#243C63'), (0.565, '#4B5170'), (0.60, '#9C6B6E'),
                (0.625, '#E09A70'), (0.638, '#F3B37E'), (1.0, '#F3B37E'),
            ]
        else:
            stops = [
                (0.00, '#040812'), (0.16, '#0A1730'), (0.34, '#162A4E'),
                (0.46, '#34395F'), (0.535, '#774E64'), (0.585, '#C56C4C'),
                (0.618, '#F09A55'), (0.638, '#FFC06E'), (1.0, '#FFC06E'),
            ]
        sky = vertical_gradient(self.w, self.h, stops)
        # Stars, denser toward the top edge.
        stars = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(stars)
        count = max(40, int(self.w * self.h / 55_000))
        for _ in range(count):
            x = self.rng.uniform(0, self.w)
            y = self.rng.uniform(0.015, 0.48) * self.h
            fade = clamp((0.50 * self.h - y) / (0.50 * self.h), 0.0, 1.0)
            alpha = int(clamp(self.rng.uniform(0.25, 0.95) * fade * 210, 0, 255))
            r = self.rng.uniform(0.5, 1.7) * self.s
            draw.ellipse([x - r, y - r, x + r, y + r], fill=(235, 238, 255, alpha))
        sky.alpha_composite(stars)
        # Soft horizontal haze above the horizon.
        haze = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        hd = ImageDraw.Draw(haze)
        hd.rectangle([0, int(0.54 * self.h), self.w, int(0.66 * self.h)], fill=(255, 154, 92, 36))
        haze = haze.filter(ImageFilter.GaussianBlur(18 * self.s))
        sky.alpha_composite(haze)
        # Sun glow and disc.
        cx, cy = self.sun
        glow = radial_glow(self.w, self.h, cx, cy, 0.36 * self.h, (255, 168, 92), 0.72, 2.1)
        sky.alpha_composite(glow)
        corona = radial_glow(self.w, self.h, cx, cy, 0.10 * self.h, (255, 232, 180), 0.95, 1.6)
        sky.alpha_composite(corona)
        disc = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        dd = ImageDraw.Draw(disc)
        radius = 0.026 * self.h
        dd.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=(255, 241, 200, 255))
        disc = disc.filter(ImageFilter.GaussianBlur(1.6 * self.s))
        sky.alpha_composite(disc)
        return sky

    def _make_clouds(self):
        strip_width = int(self.w * 1.85)
        layer = Image.new("RGBA", (strip_width, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(layer)
        rng = np.random.default_rng(self.seed + 99)
        puffs = 18 if self.look == "dusk" else 12
        for _ in range(puffs):
            cx = rng.uniform(0, strip_width)
            cy = rng.uniform(0.085, 0.50) * self.h
            warm = clamp((cy / self.h - 0.20) / 0.28, 0.0, 1.0)
            length = rng.uniform(0.16, 0.40) * self.w
            thickness = rng.uniform(0.018, 0.046) * self.h
            base_colour = np.array([48, 65, 105]) * (1 - warm) + np.array([223, 129, 92]) * warm
            base_alpha = int(rng.uniform(38, 78) + 26 * warm)
            # Several overlapping lobes per cloud, with the lower edge lit warm.
            for lobe in range(7):
                ox = rng.normal(0.0, length * 0.24)
                oy = rng.normal(0.0, thickness * 0.55)
                rx = rng.uniform(0.35, 0.62) * length
                ry = rng.uniform(0.35, 0.70) * thickness
                tint = np.array(base_colour) * rng.uniform(0.84, 1.12)
                colour = tuple(int(clamp(v, 0, 255)) for v in tint)
                draw.ellipse(
                    [cx + ox - rx, cy + oy - ry, cx + ox + rx, cy + oy + ry],
                    fill=(*colour, int(base_alpha * rng.uniform(0.60, 1.0))),
                )
            lit_y = cy + thickness * 0.55
            draw.ellipse(
                [cx - length * 0.5, lit_y - thickness * 0.3, cx + length * 0.5, lit_y + thickness * 0.4],
                fill=(238, 150, 104, int(base_alpha * 0.55)),
            )
        layer = layer.filter(ImageFilter.GaussianBlur(15 * self.s))
        return layer

    def _make_ridges(self):
        height = self.h
        width = self.w
        layer = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        far = make_ridge(
            width, height, 0.612,
            [(0.04, 0.15, 0.055), (0.17, 0.12, 0.075), (0.30, 0.13, 0.050),
             (0.42, 0.08, 0.025), (0.55, 0.06, 0.008), (0.68, 0.08, 0.020),
             (0.80, 0.12, 0.052), (0.94, 0.15, 0.082)],
            self.seed + 1, roughness=0.010
        )
        far_layer = ridge_layer(width, height, far, (77, 75, 108, 255))
        fd = ImageDraw.Draw(far_layer)
        fd.line(far, fill=(255, 177, 116, 78), width=max(1, int(2.0 * self.s)))
        layer.alpha_composite(far_layer)
        mid = make_ridge(
            width, height, 0.668,
            [(0.02, 0.16, 0.098), (0.14, 0.13, 0.060), (0.27, 0.15, 0.090),
             (0.40, 0.10, 0.042), (0.53, 0.08, 0.022), (0.65, 0.11, 0.050),
             (0.79, 0.13, 0.075), (0.93, 0.16, 0.105)],
            self.seed + 2, roughness=0.013
        )
        layer.alpha_composite(ridge_layer(width, height, mid, (27, 39, 63, 255)))
        # Warm haze that dissolves the mountain bases into the valley.
        haze = Image.new("RGBA", (width, height), (0, 0, 0, 0))
        hd = ImageDraw.Draw(haze)
        hd.rectangle([0, int(0.585 * height), width, int(0.655 * height)], fill=(255, 161, 98, 30))
        haze = haze.filter(ImageFilter.GaussianBlur(13 * self.s))
        layer.alpha_composite(haze)
        return layer

    def _make_water(self):
        top = int(self.horizon)
        water = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        gradient = vertical_gradient(
            self.w, self.h, [(0.0, '#121C2F'), (0.5, '#0C1526'), (1.0, '#050A13')]
        )
        crop_from = int(0.638 * self.h)
        crop_to = int(0.82 * self.h)
        piece = gradient.crop((0, 0, self.w, crop_to - crop_from))
        water.paste(piece, (0, crop_from))
        # Warm sun reflection: a soft column and broken highlight lines.
        reflection = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        rd = ImageDraw.Draw(reflection)
        cx = self.sun[0]
        col_w = 0.024 * self.w
        for step in range(42):
            f = step / 41.0
            y = self.horizon + f * 0.115 * self.h
            width_here = col_w * (0.55 + f * 1.8) * self.rng.uniform(0.55, 1.2)
            x = cx + self.rng.normal(0.0, 0.018 * self.w * (0.4 + f))
            alpha = int(clamp((1.0 - f) * 155 + 20, 0, 180))
            seg = self.rng.uniform(0.35, 1.0) * width_here
            rd.rounded_rectangle(
                [x - seg, y, x + seg, y + (1.2 + 2.6 * self.s)],
                radius=2 * self.s,
                fill=(255, 171, 104, alpha),
            )
        reflection = reflection.filter(ImageFilter.GaussianBlur(1.7 * self.s))
        water.alpha_composite(reflection)
        # Dark reflection of the mountains just below the horizon.
        bands = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        bd = ImageDraw.Draw(bands)
        bd.rectangle([0, int(self.horizon), self.w, int(self.horizon + 0.012 * self.h)], fill=(8, 14, 26, 170))
        bands = bands.filter(ImageFilter.GaussianBlur(3 * self.s))
        water.alpha_composite(bands)
        return water

    def _make_ground(self):
        layer = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(layer)
        width, height = self.w, self.h
        # Shoreline. High at the edges, low in the middle, so the lake and
        # trail remain visible in the centre.
        xs = np.linspace(0.0, width, 280)
        fraction = (xs - 0.565 * width) / (0.5 * width)
        shore_y = 0.800 * height - 0.092 * height * (np.abs(fraction) ** 1.55)
        rng = np.random.default_rng(self.seed + 7)
        knots = np.linspace(0.0, width, 40)
        shore_y += np.interp(xs, knots, rng.normal(0.0, 0.004 * height, knots.size))
        points = list(zip(xs.tolist(), shore_y.tolist()))
        draw.polygon([(0, height)] + points + [(width, height)], fill=(5, 10, 19, 255))
        draw.line(points, fill=(181, 121, 82, 72), width=max(1, int(2.0 * self.s)))
        # Grass / reeds along the shore, for a tactile foreground.
        for _ in range(90):
            x = rng.uniform(0, width)
            y = float(np.interp(x, xs, shore_y))
            if 0.40 * width < x < 0.72 * width:
                continue
            blade = rng.uniform(0.004, 0.014) * height
            draw.line([(x, y + 2), (x + rng.normal(0, 2.2 * self.s), y - blade)],
                      fill=(6, 12, 18, 230), width=max(1, int(1.4 * self.s)))
        # Trail.
        ts, ys, centres, halves, left, right = trail_geometry(width, height)
        polygon = left + list(reversed(right))
        draw.polygon(polygon, fill=(27, 36, 53, 255))
        draw.line(left, fill=(133, 102, 79, 96), width=max(1, int(2.0 * self.s)))
        draw.line(right, fill=(9, 15, 25, 255), width=max(1, int(2.4 * self.s)))
        # Subtle centre sheen.
        for t in np.linspace(0.05, 0.95, 16):
            y, c, hw = trail_center(np.array([t]), width, height)
            draw.ellipse([float(c[0] - hw[0] * 0.45), float(y[0] - 0.007 * height),
                          float(c[0] + hw[0] * 0.45), float(y[0] + 0.007 * height)],
                         fill=(78, 72, 78, 34))
        # Fence posts along the right edge of the trail.
        post_ts = [0.10, 0.24, 0.40, 0.58, 0.78, 0.99]
        for t in post_ts:
            y_arr, c_arr, hw_arr = trail_center(np.array([t]), width, height)
            y, c, hw = float(y_arr[0]), float(c_arr[0]), float(hw_arr[0])
            post_x = c + hw + (0.028 + 0.035 * t) * width
            post_h = (0.032 + 0.080 * t) * height
            post_w = max(1.5, (0.0035 + 0.011 * t) * width)
            draw.rounded_rectangle([post_x - post_w / 2, y - post_h, post_x + post_w / 2, y + 0.004 * height],
                                   radius=post_w / 2, fill=(7, 12, 21, 255))
            cap_w = post_w * 0.9
            draw.ellipse([post_x - cap_w, y - post_h - cap_w * 0.45, post_x + cap_w, y - post_h + cap_w * 0.45],
                         fill=(173, 112, 76, 145))
        # Lantern post on the left.
        pole_x = 0.235 * width
        pole_base = 0.905 * height
        pole_top = 0.705 * height
        pole_w = max(2.0, 0.0065 * width)
        draw.rounded_rectangle([pole_x - pole_w / 2, pole_top, pole_x + pole_w / 2, pole_base],
                               radius=pole_w / 2, fill=(4, 8, 14, 255))
        draw.line([(pole_x, pole_top + 0.004 * height), (0.285 * width, pole_top + 0.004 * height)],
                  fill=(4, 8, 14, 255), width=max(2, int(0.004 * width)))
        lantern_x = 0.285 * width
        lantern_y = pole_top + 0.032 * height
        lantern_w = 0.026 * width
        lantern_h = 0.044 * height
        draw.line([(lantern_x, pole_top + 0.004 * height), (lantern_x, lantern_y - lantern_h / 2)],
                  fill=(4, 8, 14, 255), width=max(1, int(1.5 * self.s)))
        draw.rounded_rectangle([lantern_x - lantern_w / 2, lantern_y - lantern_h / 2,
                                lantern_x + lantern_w / 2, lantern_y + lantern_h / 2],
                               radius=lantern_w * 0.22, fill=(255, 182, 92, 255))
        draw.rectangle([lantern_x - lantern_w * 0.62, lantern_y - lantern_h / 2 - 0.006 * height,
                        lantern_x + lantern_w * 0.62, lantern_y - lantern_h / 2], fill=(4, 8, 14, 255))
        draw.line([(lantern_x - lantern_w * 0.2, lantern_y - lantern_h / 2),
                   (lantern_x - lantern_w * 0.2, lantern_y + lantern_h / 2)], fill=(90, 55, 33, 150), width=1)
        draw.line([(lantern_x + lantern_w * 0.2, lantern_y - lantern_h / 2),
                   (lantern_x + lantern_w * 0.2, lantern_y + lantern_h / 2)], fill=(90, 55, 33, 150), width=1)
        self.lantern = (lantern_x, lantern_y, lantern_w, lantern_h)
        # A couple of dark foreground rocks in the lower corners.
        for cx, cy, rx, ry in [(0.08, 0.975, 0.18, 0.055), (0.92, 1.00, 0.20, 0.075)]:
            draw.ellipse([(cx - rx) * width, (cy - ry) * height, (cx + rx) * width, (cy + ry) * height],
                         fill=(4, 8, 14, 255))
        return layer

    def _make_vignette(self):
        ys, xs = np.mgrid[0:self.h, 0:self.w]
        nx = (xs - self.w / 2) / (self.w / 2)
        ny = (ys - self.h / 2) / (self.h / 2)
        d = np.clip(np.sqrt(nx * nx + ny * ny) / 1.35, 0.0, 1.0)
        mask = 1.0 - 0.34 * (d ** 2.2)
        return mask

    def _compose_base(self, time_seconds):
        img = self.sky.copy()
        # Drift the cloud strip slowly. The strip is wider than the frame.
        travel = max(0, self.clouds.width - self.w)
        offset = int((time_seconds / 26.0) * travel) % max(1, travel + 1)
        img.alpha_composite(self.clouds.crop((offset, 0, offset + self.w, self.h)))
        img.alpha_composite(self.ridges)
        img.alpha_composite(self.water)
        self._draw_shimmer(img, time_seconds)
        if self.ground is None:
            self.ground = self._make_ground()
        img.alpha_composite(self.ground)
        self._draw_dashes(img, time_seconds)
        self._draw_birds(img, time_seconds)
        self._draw_drone(img, time_seconds)
        self._draw_lantern_glow(img, time_seconds)
        return img

    def _draw_shimmer(self, img, time_seconds):
        overlay = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        rng = np.random.default_rng(self.seed + 33)
        sx, _ = self.sun
        for i in range(26):
            f = rng.uniform(0.0, 1.0)
            y = self.horizon + 0.006 * self.h + f * 0.082 * self.h
            speed = rng.uniform(0.5, 1.4)
            drift = math.sin(time_seconds * speed + i * 1.7) * 0.012 * self.w
            x = sx + rng.normal(0.0, 0.035 * self.w * (0.5 + f)) + drift
            half = rng.uniform(0.004, 0.04) * self.w * (0.6 + 0.8 * f)
            pulse = 0.55 + 0.45 * math.sin(time_seconds * rng.uniform(0.7, 1.7) + i)
            alpha = int(clamp((1.0 - f * 0.65) * 120 * pulse + 20, 0, 160))
            draw.rounded_rectangle([x - half, y, x + half, y + max(1.0, 1.7 * self.s)],
                                   radius=1.5 * self.s, fill=(255, 187, 122, alpha))
        img.alpha_composite(overlay.filter(ImageFilter.GaussianBlur(0.8 * self.s)))

    def _draw_dashes(self, img, time_seconds):
        overlay = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        shift = (time_seconds * 0.10) % 1.0
        for k in range(8):
            t = (k / 8.0 + shift) % 1.0
            if t < 0.035:
                continue
            y_arr, c_arr, hw_arr = trail_center(np.array([t]), self.w, self.h)
            y, c, hw = float(y_arr[0]), float(c_arr[0]), float(hw_arr[0])
            dash_len = (0.004 + 0.014 * t) * self.h
            dash_w = max(1.5, (0.0018 + 0.0065 * t) * self.w)
            alpha = int(clamp(40 + 95 * t, 0, 150))
            draw.rounded_rectangle([c - dash_w, y - dash_len / 2, c + dash_w, y + dash_len / 2],
                                   radius=dash_w, fill=(208, 178, 132, alpha))
        img.alpha_composite(overlay)

    def _draw_birds(self, img, time_seconds):
        overlay = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        birds = [(0.33, 0.235, 1.00, 9), (0.39, 0.275, 0.78, 13), (0.47, 0.225, 0.62, 17),
                 (0.55, 0.305, 0.52, 21)]
        for index, (fx, fy, scale, phase) in enumerate(birds):
            x = fx * self.w + math.sin(time_seconds * 0.35 + phase) * 0.012 * self.w + time_seconds * 0.0025 * self.w
            y = fy * self.h + math.sin(time_seconds * 0.8 + phase) * 0.006 * self.h
            span = 0.012 * self.w * scale
            flap = 0.35 + 0.35 * math.sin(time_seconds * 3.2 + phase)
            draw.arc([x - span, y - span * flap, x, y + span * 0.3], 205, 335,
                     fill=(8, 13, 24, 190), width=max(1, int(1.5 * self.s)))
            draw.arc([x, y - span * flap, x + span, y + span * 0.3], 205, 335,
                     fill=(8, 13, 24, 190), width=max(1, int(1.5 * self.s)))
        img.alpha_composite(overlay)

    def _draw_drone(self, img, time_seconds):
        overlay = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)
        x = 0.69 * self.w + math.sin(0.55 * time_seconds + 0.4) * 0.055 * self.w
        y = 0.295 * self.h + math.sin(1.15 * time_seconds) * 0.010 * self.h
        span = 0.028 * self.w
        body_w = span * 0.42
        body_h = span * 0.20
        arm = max(1, int(1.2 * self.s))
        draw.line([(x - span, y - span * 0.08), (x + span, y - span * 0.08)], fill=(10, 16, 28, 235), width=arm)
        draw.line([(x - span * 0.85, y - span * 0.26), (x + span * 0.85, y - span * 0.26)], fill=(10, 16, 28, 235), width=arm)
        draw.rounded_rectangle([x - body_w / 2, y - body_h / 2, x + body_w / 2, y + body_h / 2],
                               radius=body_h * 0.35, fill=(6, 12, 21, 245))
        for rotor in (-span, span):
            draw.line([(x + rotor, y - span * 0.08), (x + rotor, y - span * 0.26)],
                      fill=(10, 16, 28, 235), width=arm)
            draw.ellipse([x + rotor - span * 0.28, y - span * 0.29, x + rotor + span * 0.28, y - span * 0.22],
                         fill=(18, 24, 38, 205))
        blink = 0.5 + 0.5 * math.sin(time_seconds * 5.0 + 1.0)
        draw.ellipse([x - span * 0.13, y + body_h * 0.15, x - span * 0.02, y + body_h * 0.26],
                     fill=(255, 82, 68, int(120 + 120 * blink)))
        draw.ellipse([x + span * 0.10, y - span * 0.05, x + span * 0.19, y + span * 0.04],
                     fill=(104, 242, 187, 180))
        img.alpha_composite(overlay)

    def _draw_lantern_glow(self, img, time_seconds):
        lantern_x, lantern_y, lantern_w, lantern_h = self.lantern
        pulse = 0.82 + 0.18 * math.sin(time_seconds * 1.8) + 0.04 * math.sin(time_seconds * 4.7)
        glow = radial_glow(self.w, self.h, lantern_x, lantern_y, 0.115 * self.h,
                           (255, 170, 88), 0.52 * pulse, 2.0)
        img.alpha_composite(glow)

    # -- overlays --------------------------------------------------------------
    def _fonts_for(self):
        if self._fonts is None:
            self._fonts = {
                "label": load_font(["bahnschrift.ttf", "segoeuib.ttf"], 0.0145 * self.h),
                "body": load_font(["segoeui.ttf"], 0.0125 * self.h),
                "small": load_font(["segoeui.ttf"], 0.0108 * self.h),
                "mono": load_font(["consola.ttf"], 0.0118 * self.h),
                "brand": load_font(["bahnschrift.ttf", "segoeuib.ttf"], 0.0175 * self.h),
            }
        return self._fonts

    def _pill(self, draw, xy, text, font, fg=(255, 246, 232, 235), bg=(5, 10, 20, 168),
              dot=None, anchor="la", pad_x=None, pad_y=None):
        pad_x = 0.011 * self.w if pad_x is None else pad_x
        pad_y = 0.0065 * self.h if pad_y is None else pad_y
        bbox = draw.textbbox((0, 0), text, font=font)
        text_w = bbox[2] - bbox[0]
        text_h = bbox[3] - bbox[1]
        dot_space = 0.0
        if dot is not None:
            dot_space = 0.016 * self.w
        total_w = text_w + pad_x * 2 + dot_space
        total_h = text_h + pad_y * 2
        x, y = xy
        if anchor.endswith("a") and anchor.startswith("r"):
            x -= total_w
        if anchor.startswith("m"):
            x -= total_w / 2
        if anchor.endswith("m"):
            y -= total_h / 2
        draw.rounded_rectangle([x, y, x + total_w, y + total_h], radius=total_h / 2.2, fill=bg)
        text_x = x + pad_x
        if dot is not None:
            cy = y + total_h / 2
            r = 0.0046 * self.h
            draw.ellipse([x + pad_x + r * 0.2 - r, cy - r, x + pad_x + r * 0.2 + r, cy + r], fill=dot)
            text_x += dot_space
        draw.text((text_x, y + pad_y - bbox[1]), text, font=font, fill=fg)
        return x, y, total_w, total_h

    def _draw_wm_text(self, base, text, xy, font, fg, anchor="la"):
        draw = ImageDraw.Draw(base)
        bbox = draw.textbbox((0, 0), text, font=font)
        w = bbox[2] - bbox[0]
        x, y = xy
        if anchor.startswith("r"):
            x -= w
        elif anchor.startswith("m"):
            x -= w / 2
        draw.text((x, y - bbox[1]), text, font=font, fill=fg)

    def draw_watermark(self, img, time_seconds=None):
        fonts = self._fonts_for()
        layer = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
        draw = ImageDraw.Draw(layer)
        margin_x = 0.042 * self.w
        margin_y = 0.030 * self.h
        # Top-left simulation badge + location line.
        self._pill(draw, (margin_x, margin_y), "SIMULATED CAMERA", fonts["label"],
                   fg=(255, 244, 228, 240), dot=(255, 178, 70, 255))
        # The second line is drawn as a separate pill below the first.
        self._pill(draw, (margin_x, margin_y + 0.038 * self.h),
                   "DUSK TRAIL  ·  2026-12-20 17:42:08", fonts["small"],
                   fg=(236, 229, 218, 228), bg=(5, 10, 20, 150))
        # Top-right GPS pill.
        self._pill(draw, (self.w - margin_x, margin_y), "10.7769° N   106.7009° E", fonts["mono"],
                   fg=(228, 238, 250, 225), bg=(5, 10, 20, 135), anchor="ra")
        # Bottom-left brand and lens line.
        brand_y = self.h - margin_y - 0.040 * self.h
        draw.text((margin_x, brand_y), "FIELDCAM", font=fonts["brand"], fill=(255, 178, 70, 245))
        bb = draw.textbbox((0, 0), "FIELDCAM", font=fonts["brand"])
        self._draw_wm_text(layer, "  ·  26 mm  ƒ/1.6  1/60 s  ISO 64",
                           (margin_x + (bb[2] - bb[0]) + 0.004 * self.w, brand_y + 0.002 * self.h),
                           fonts["body"], (235, 228, 217, 225))
        self._draw_wm_text(layer, "PROCEDURAL SCENE  ·  NO REAL CAMERA OR SENSORS USED",
                           (margin_x, self.h - margin_y - 0.001 * self.h), fonts["small"],
                           (203, 201, 200, 160))
        if time_seconds is not None:
            seconds = int(time_seconds)
            timecode = f"00:00:{seconds % 60:02d}.{min(99, int((time_seconds % 1) * 100)):02d}"
            self._pill(draw, (self.w - margin_x, self.h - margin_y - 0.038 * self.h), timecode,
                       fonts["mono"], fg=(255, 245, 229, 235), bg=(5, 10, 20, 165), anchor="ra")
        img.alpha_composite(layer)
        return img

    def render(self, time_seconds=0.0, watermark=True, mark_video=False):
        img = self._compose_base(float(time_seconds))
        rgb = np.asarray(img.convert("RGB"), dtype=float)
        rgb *= self.vignette[..., None]
        img = Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
        if watermark:
            self.draw_watermark(img, time_seconds if mark_video else None)
        return img.convert("RGB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", default=str(ROOT / "DemoMedia"))
    parser.add_argument("--skip-video", action="store_true")
    parser.add_argument("--skip-photo", action="store_true")
    parser.add_argument("--frames", type=int, default=80)
    parser.add_argument("--fps", type=int, default=20)
    args = parser.parse_args()
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    if not args.skip_photo:
        print("Rendering 1200x1600 simulated photo...")
        photo = SceneRenderer(1200, 1600, seed=SEED).render(0.0)
        photo_path = out_dir / "simulated-landscape-photo.jpg"
        photo.save(photo_path, "JPEG", quality=90, subsampling=0, optimize=True)
        print(f"  wrote {photo_path.name} ({photo_path.stat().st_size:,} bytes)")
        thumb = photo.resize((360, 480), Image.Resampling.LANCZOS)
        thumb_path = out_dir / "simulated-landscape-thumbnail.jpg"
        thumb.save(thumb_path, "JPEG", quality=86, optimize=True)
        print(f"  wrote {thumb_path.name} ({thumb_path.stat().st_size:,} bytes)")
        # Camera-screen background: same procedural scene without the burned-in watermark,
        # because the interactive preview draws its own on-screen HUD and badges.
        camera = SceneRenderer(1200, 1600, seed=SEED).render(0.0, watermark=False)
        camera_path = out_dir / "simulated-camera-preview.jpg"
        camera.save(camera_path, "JPEG", quality=90, subsampling=0, optimize=True)
        print(f"  wrote {camera_path.name} ({camera_path.stat().st_size:,} bytes)")

    if not args.skip_video:
        ffmpeg = FFMPEG
        if not ffmpeg.exists():
            found = shutil.which("ffmpeg")
            if not found:
                raise SystemExit("ffmpeg not found; install FFmpeg or pass --skip-video")
            ffmpeg = Path(found)
        width, height = 540, 960
        print(f"Rendering {args.frames} video frames at {width}x{height}...")
        renderer = SceneRenderer(width, height, seed=SEED)
        temp_dir = Path(tempfile.mkdtemp(prefix="fieldcam-demo-frames-", dir=str(ROOT / ".tools")))
        try:
            for index in range(args.frames):
                t = index / args.fps
                frame = renderer.render(t, mark_video=True)
                frame.save(temp_dir / f"frame_{index:04d}.png")
                if index % 10 == 0:
                    print(f"  frame {index + 1}/{args.frames}", flush=True)
            video_path = out_dir / "simulated-landscape-video.mp4"
            cmd = [str(ffmpeg), "-y", "-hide_banner", "-loglevel", "error",
                   "-framerate", str(args.fps), "-i", str(temp_dir / "frame_%04d.png"),
                   "-c:v", "libx264", "-preset", "medium", "-crf", "20",
                   "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(video_path)]
            subprocess.run(cmd, check=True)
            print(f"  wrote {video_path.name} ({video_path.stat().st_size:,} bytes)")
        finally:
            shutil.rmtree(temp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Draws Tallow's built-in particle textures (Engine/assets/particles/*.png) from maths, with a fixed seed.

Run from anywhere: python3 tools/make_particle_textures.py
Needs numpy and Pillow. Every picture is grey with its shape in the alpha channel. The outer border is always alpha 0,
and in the sheets every cell fades to 0 at its own border.
"""
import math
import os

import numpy as np
from PIL import Image

SEED = 20270101
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Engine", "assets", "particles")
CELL = 128
COLS = 8
ROWS = 8


def grid(w, h):
    """Pixel centres as u (across) and v (down), both from -1 to 1."""
    u = (np.arange(w) + 0.5) / w * 2 - 1
    v = (np.arange(h) + 0.5) / h * 2 - 1
    return np.meshgrid(u, v)


def smooth(e0, e1, x):
    """Smooth step from 0 at e0 to 1 at e1. Works both ways round (e0 > e1 fades out)."""
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def seg(u, v, ax, ay, bx, by):
    """Distance from each pixel to the line segment a-b."""
    px, py = u - ax, v - ay
    dx, dy = bx - ax, by - ay
    h = np.clip((px * dx + py * dy) / (dx * dx + dy * dy), 0, 1)
    return np.hypot(px - dx * h, py - dy * h)


class Noise:
    """Smooth random lattice, repeating every 64 cells."""

    def __init__(self, seed):
        self.g = np.random.default_rng(seed).random((64, 64))

    def at(self, x, y):
        xi, yi = np.floor(x), np.floor(y)
        fx, fy = x - xi, y - yi
        sx, sy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
        x0, y0 = xi.astype(int) % 64, yi.astype(int) % 64
        x1, y1 = (x0 + 1) % 64, (y0 + 1) % 64
        a, b = self.g[y0, x0], self.g[y0, x1]
        c, d = self.g[y1, x0], self.g[y1, x1]
        return (a + (b - a) * sx) * (1 - sy) + (c + (d - c) * sx) * sy


OCTAVES = [Noise(SEED + i) for i in range(4)]


def fbm(x, y):
    """Layered noise from 0 to 1, about 0.5 on average."""
    total, amp, norm, f = 0.0, 0.5, 0.0, 1.0
    for n in OCTAVES:
        total = total + amp * n.at(x * f, y * f)
        norm += amp
        amp *= 0.5
        f *= 2.03
    return total / norm


class Noise3:
    """Smooth random volume, repeating every 64 cells on each axis. z is time, so a loop is exact."""

    def __init__(self, seed):
        self.g = np.random.default_rng(seed).random((64, 64, 64))

    def at(self, x, y, z):
        xi, yi = np.floor(x), np.floor(y)
        fx, fy = x - xi, y - yi
        sx, sy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
        x0, y0 = xi.astype(int) % 64, yi.astype(int) % 64
        x1, y1 = (x0 + 1) % 64, (y0 + 1) % 64
        zf = math.floor(z)
        sz = (z - zf) ** 2 * (3 - 2 * (z - zf))
        za, zb = int(zf) % 64, (int(zf) + 1) % 64

        def plane(k):
            g = self.g[k]
            a, b = g[y0, x0], g[y0, x1]
            c, d = g[y1, x0], g[y1, x1]
            return (a + (b - a) * sx) * (1 - sy) + (c + (d - c) * sx) * sy

        return plane(za) * (1 - sz) + plane(zb) * sz


VOLUMES = [Noise3(SEED + 100 + i) for i in range(3)]


def fbm3(x, y, z):
    """Layered volume noise, 0 to 1. Octave frequencies are whole numbers, so z = 64 is the same as z = 0."""
    total, amp, norm, f = 0.0, 0.5, 0.0, 1.0
    for n in VOLUMES:
        total = total + amp * n.at(x * f, y * f, z * f)
        norm += amp
        amp *= 0.5
        f *= 2
    return total / norm


def border(u, v, fade=0.06):
    """1 inside, 0 at the outer edge of the picture (or cell)."""
    d = np.minimum(1 - np.abs(u), 1 - np.abs(v))
    return smooth(0, fade, d)


def clean(alpha):
    alpha = np.clip(alpha, 0, 1)
    alpha[0, :] = alpha[-1, :] = alpha[:, 0] = alpha[:, -1] = 0
    return alpha


def save(name, grey, alpha):
    rgba = np.zeros(alpha.shape + (4,), np.uint8)
    g = (np.clip(np.broadcast_to(grey, alpha.shape), 0, 1) * 255 + 0.5).astype(np.uint8)
    rgba[..., 0] = rgba[..., 1] = rgba[..., 2] = g
    rgba[..., 3] = (np.clip(alpha, 0, 1) * 255 + 0.5).astype(np.uint8)
    Image.fromarray(rgba, "RGBA").save(os.path.join(OUT, name + ".png"), optimize=True)


def single(name, w, h, fn):
    u, v = grid(w, h)
    grey, alpha = fn(u, v)
    save(name, grey, clean(alpha * border(u, v)))


def sheet(name, frame_fn, frames=COLS * ROWS, loop=False):
    """A grid of frames, left to right then top to bottom. p runs 0 to 1; with loop, p=1 is the first frame again."""
    grey_out = np.zeros((CELL * ROWS, CELL * COLS))
    alpha_out = np.zeros_like(grey_out)
    u, v = grid(CELL, CELL)
    edge = border(u, v, 0.12)
    for t in range(frames):
        grey, alpha = frame_fn(u, v, t / frames if loop else t / (frames - 1))
        r, c = divmod(t, COLS)
        sl = (slice(r * CELL, (r + 1) * CELL), slice(c * CELL, (c + 1) * CELL))
        grey_out[sl] = np.broadcast_to(grey, u.shape)
        alpha_out[sl] = clean(alpha * edge)
    save(name, grey_out, alpha_out)


# --- single pictures ---

def soft(u, v):
    r = np.hypot(u, v)
    return 1.0, np.exp(-3.2 * r * r) * smooth(1.0, 0.85, r)


def spark(u, v):
    r = np.hypot(u, v)
    core = np.exp(-(r / 0.06) ** 2)
    halo = 0.3 * np.exp(-(r / 0.4) ** 2)
    return 1.0, np.clip(core + halo, 0, 1) * smooth(1.0, 0.9, r)


def ring(u, v):
    r = np.hypot(u, v)
    return 1.0, np.exp(-((r - 0.72) / 0.07) ** 2) * smooth(1.0, 0.9, r)


def star(u, v):
    r = np.hypot(u, v)
    core = np.exp(-(r / 0.07) ** 2)
    spikes = np.maximum(np.exp(-(v / 0.03) ** 2) * np.exp(-np.abs(u) / 0.45),
                        np.exp(-(u / 0.03) ** 2) * np.exp(-np.abs(v) / 0.45))
    a = np.clip(core + 0.9 * spikes + 0.12 * np.exp(-(r / 0.3) ** 2), 0, 1)
    return 1.0, a * smooth(1.0, 0.9, r)


def drop(u, v):
    # u across the 64 wide picture, v down the 128 high one; the head is at the bottom.
    streak = np.exp(-(u / 0.38) ** 2) * smooth(-1, -0.5, v) * smooth(1, 0.55, v)
    return 0.6 + 0.4 * smooth(-1, 1, v), streak


def flake(u, v):
    r = np.hypot(u, v)
    d = np.full(u.shape, 9.0)
    for k in range(6):
        th = k * math.pi / 3
        c, s = math.cos(th), math.sin(th)
        d = np.minimum(d, seg(u, v, 0, 0, 0.85 * c, 0.85 * s))
        for f, length in ((0.4, 0.22), (0.68, 0.14)):
            bx, by = f * 0.85 * c, f * 0.85 * s
            for sign in (1, -1):
                a2 = th + sign * math.radians(50)
                d = np.minimum(d, seg(u, v, bx, by, bx + length * math.cos(a2), by + length * math.sin(a2)))
    arms = smooth(0.07, 0.03, d)
    hub = np.exp(-(r / 0.09) ** 2)
    return 1.0, np.maximum(arms, hub) * smooth(1.0, 0.9, r)


def leaf(u, v):
    th = math.radians(35)
    x = math.cos(th) * u + math.sin(th) * v
    y = -math.sin(th) * u + math.cos(th) * v
    t = np.clip((y + 0.9) / 1.8, 0, 1)
    half = 0.42 * np.sin(np.pi * t) ** 0.8
    a = smooth(-0.03, 0.03, half - np.abs(x)) * smooth(0.95, 0.85, np.abs(y))
    vd = seg(x, y, 0, -0.85, 0, 0.85)
    for k in range(5):
        yk = -0.55 + 0.28 * k
        for sign in (1, -1):
            vd = np.minimum(vd, seg(x, y, 0, yk, sign * 0.3, yk + 0.25))
    vein = smooth(0.05, 0.025, vd)
    grey = (0.85 + 0.15 * t) * (1 - 0.35 * vein)
    return grey, a


def smoke(u, v):
    r = np.hypot(u, v)
    n = fbm(u * 2.4 + 3.0, v * 2.4 + 3.0)
    fall = smooth(1.0, 0.25, r)
    return 0.82 + 0.18 * n, fall * np.clip((n - 0.3) * 2.2, 0, 1)


# --- sheets ---

def smoke_frame(u, v, p):
    # Round and dense at first; the edge warps, erodes and thins until alpha is about 0.1 at the last picture.
    warp1 = fbm(u * 2.0 + 5.0, v * 2.0 + 5.0) - 0.5
    warp2 = fbm(u * 2.0 + 9.0, v * 2.0 + 9.0) - 0.5
    r = np.hypot(u, v) + 0.4 * p * (fbm(u * 3.0 + 2.0, v * 3.0 + 2.0) - 0.5)
    fall = smooth(0.85, 0.3, r)
    n = fbm(u * 2.4 + 3.0 + 2.0 * p * warp1, v * 2.4 + 3.0 + 2.0 * p * warp2)
    thr = 0.2 + 0.5 * p
    a = fall * smooth(thr - 0.1, thr + 0.1, n) * (1 - 0.9 * p)
    return 0.75 + 0.25 * n, a


def fire_frame(u, v, p):
    # A round-bottomed teardrop whose edge is torn by scrolling noise that grows towards the top.
    # p runs over one loop (the sheet wraps), so the noise z axis is the loop time.
    z = p * 64
    Y = 1 - v                                   # 0 at the bottom of the cell, 2 at the top
    s = Y / 2
    bulb = 0.5 - np.hypot(u, Y - 0.75)
    tail_w = 0.5 * np.clip(1 - (Y - 0.75) / 1.15, 0, 1) ** 1.3
    tail = np.where(Y > 0.75, tail_w - np.abs(u), -1.0)
    sdf = np.maximum(bulb, tail)
    tear = fbm3(u * 3.0, Y * 1.5, z) - 0.5
    sdf = sdf + tear * 0.5 * (0.15 + s)
    a = smooth(-0.04, 0.08, sdf)
    inner = np.clip(sdf / 0.5, 0, 1)
    grey = np.clip(0.35 + 0.65 * inner ** 0.6 + 0.25 * (1 - s) * inner, 0, 1)
    return grey, a


# Seven overlapping balls make one cauliflower. Fixed per seed.
_rng = np.random.default_rng(SEED + 7)
BALLS = [(0.0, 0.0, 0.42)] + [
    (d * math.cos(a), d * math.sin(a), rad)
    for d, a, rad in zip(_rng.uniform(0.15, 0.4, 6), _rng.uniform(0, 2 * math.pi, 6), _rng.uniform(0.28, 0.38, 6))
]


def explosion_frame(u, v, p):
    # The cluster swells fast then slows (ease out), is hot in the middle and dark in the creases,
    # and holes erode in everywhere until it is gone by the last picture.
    k = 0.3 + 0.7 * (1 - (1 - p) ** 3)
    field = np.full(u.shape, -1.0)
    for cx, cy, rad in BALLS:
        field = np.maximum(field, rad * k - np.hypot(u - cx * k, v - cy * k))
    lump = field + 0.08 * (fbm(u * 5.0 + 1.0, v * 5.0 + 1.0) - 0.5)
    a = smooth(-0.04, 0.06, lump)
    thr = 0.2 + 0.6 * p ** 1.5
    a = a * smooth(thr - 0.08, thr + 0.08, fbm(u * 6.0 + 3.0, v * 6.0 + 3.0))
    a = a * (1 - smooth(0.5, 1.0, p))
    hot = np.clip(lump / (0.35 * k), 0, 1)
    crease = np.clip(0.6 + 0.8 * (fbm(u * 7.0, v * 7.0) - 0.5), 0.3, 1)
    grey = np.clip((0.3 + 0.7 * hot ** 0.7) * crease, 0, 1)
    return grey, a


def main():
    os.makedirs(OUT, exist_ok=True)
    single("soft", 128, 128, soft)
    single("spark", 128, 128, spark)
    single("ring", 256, 256, ring)
    single("star", 128, 128, star)
    single("drop", 64, 128, drop)
    single("flake", 128, 128, flake)
    single("leaf", 128, 128, leaf)
    single("smoke", 256, 256, smoke)
    sheet("smoke_sheet", smoke_frame)
    sheet("fire_sheet", fire_frame, loop=True)
    sheet("explosion_sheet", explosion_frame)
    total = 0
    for name in sorted(os.listdir(OUT)):
        if name.endswith(".png"):
            total += os.path.getsize(os.path.join(OUT, name))
            print(f"{name}: {os.path.getsize(os.path.join(OUT, name))} bytes")
    print(f"total: {total} bytes")


if __name__ == "__main__":
    main()

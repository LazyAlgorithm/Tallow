#!/usr/bin/env python3
"""Draws Tallow's built-in particle textures (Engine/assets/particles/*.png) from maths, with a fixed seed.

Run from anywhere: python3 tools/make_particle_textures.py
Needs numpy and Pillow. Every picture but the fire is grey, with its shape in the alpha channel. The outer border is always alpha 0,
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


def sheet(name, frame_fn, frames=COLS * ROWS):
    """A grid of frames, left to right then top to bottom. p runs 0 to 1."""
    grey_out = np.zeros((CELL * ROWS, CELL * COLS))
    alpha_out = np.zeros_like(grey_out)
    u, v = grid(CELL, CELL)
    edge = border(u, v, 0.12)
    for t in range(frames):
        grey, alpha = frame_fn(u, v, t / (frames - 1))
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


# Heat to colour: dark orange at the edge, pale yellow in the middle.
HEAT = (0, 0.15, 0.35, 0.55, 0.75, 1)
FIRE = ((0.75, 0.08, 0.01), (0.9, 0.14, 0.02), (1, 0.32, 0.04), (1, 0.54, 0.1), (1, 0.78, 0.3), (1, 0.94, 0.66))


def flames(n, frames, steps=5):
    """Heat over time of a small fire in a box of n x n: a fluid that rises where it is hot, swells, curls and cools."""
    phase = np.random.default_rng(5).uniform(0, 2 * math.pi, (2, 5))
    yy, xx = np.mgrid[0:n, 0:n].astype(float)
    x, y = (xx - n / 2) / n, yy / n                 # y runs up
    k = np.fft.fftfreq(n) * 2 * np.pi
    kx, ky = np.meshgrid(k, k)
    k2 = kx ** 2 + ky ** 2
    k2[0, 0] = 1

    def sample(f, px, py):
        xi, yi = np.floor(px).astype(int), np.floor(py).astype(int)
        fx, fy = px - xi, py - yi
        x0, x1, y0, y1 = xi % n, (xi + 1) % n, yi % n, (yi + 1) % n
        return (f[y0, x0] * (1 - fx) + f[y0, x1] * fx) * (1 - fy) + (f[y1, x0] * (1 - fx) + f[y1, x1] * fx) * fy

    def around(f):
        return np.roll(f, 1, 0), np.roll(f, -1, 0), np.roll(f, 1, 1), np.roll(f, -1, 1)

    u, v, heat = np.zeros((n, n)), np.zeros((n, n)), np.zeros((n, n))
    wide = 0.28
    bed = 0.085 + 0.06 * (x / wide) ** 2
    top = np.clip((y - 0.86) / 0.12, 0, 1)
    wall = 1 - 0.25 * (top + np.clip((0.03 - y) / 0.03, 0, 1))
    dt, t, out = 1 / 30 / steps, 0.0, []
    for frame in range(70 + frames):                # the first 70 let it catch
        for _ in range(steps):
            t += dt
            w = v + 80 * n / 256 * np.clip(y / 0.15, 0, 1)
            # Carried along, with the blur this gives taken out again (MacCormack).
            px, py = xx - u * dt, yy - w * dt
            moved = sample(heat, px, py)
            sharp = moved + 0.5 * (heat - sample(moved, xx + u * dt, yy + w * dt))
            near = (moved,) + around(moved)
            heat = np.clip(sharp, np.min(near, 0), np.max(near, 0))
            u, v = sample(u, px, py), sample(v, px, py)
            tongues = sum(np.sin(x * f * 6.28 + phase[0, i] + t * s) + 0.5 * np.sin(x * f * 4.1 - t * s * 1.7 + phase[1, i])
                          for i, (f, s) in enumerate(((3, 2.3), (5, -3.7), (8, 5.1), (13, -7), (19, 9)))) / 5
            fuel = np.clip(1 - np.abs(x / wide) ** 2.5, 0, 1) * np.exp(-((y - bed) / 0.028) ** 2) * (0.85 + 0.55 * tongues)
            heat = np.maximum(heat, np.clip(fuel * 1.2, 0, 1))
            heat = heat + 0.18 / steps * (sum(around(heat)) - 4 * heat)
            # The sides burn out lower than the middle.
            heat = np.maximum(heat - 2.0 * (1 + 5 * (np.abs(x) / wide) ** 2) * dt * (0.4 + 1.6 * (1 - heat)), 0)
            v = v + dt * 1000 * heat * n / 256
            u = u * (1 - 0.5 * dt)
            # Keeps small curls turning.
            low, high = around(u)[:2]
            left, right = around(v)[2:]
            curl = (right - left - high + low) * 0.5
            a, b, c, d = around(np.abs(curl))
            gx, gy = (d - c) * 0.5, (b - a) * 0.5
            m = np.hypot(gx, gy) + 1e-5
            u, v = (u + dt * 7 * gy / m * curl) * wall, (v - dt * 7 * gx / m * curl) * wall
            heat = heat * (1 - 0.15 * top)
            # Air is pushed aside only where it burns.
            fu, fv = np.fft.fft2(u), np.fft.fft2(v)
            q = (kx * fu + ky * fv + 1j * np.fft.fft2(4 * heat)) / k2
            u, v = np.fft.ifft2(fu - kx * q).real, np.fft.ifft2(fv - ky * q).real
        if frame >= 70:
            out.append(heat[::-1])
    return out


def fire_sheet(cell=192, frames=COLS * ROWS, over=14):
    """Whole flames, in colour. The end fades into what came before the start, so that it loops."""
    n = 256
    run = flames(n, frames + over)
    u, v = grid(n, n)
    fade = smooth(0, 0.12, (1 - v) / 2 - 0.03 - 1.5 * (u / 2) ** 2) * border(u, v, 0.12)
    sheet_out = np.zeros((cell * ROWS, cell * COLS, 4), np.uint8)
    for t in range(frames):
        heat = run[t + over]
        if t >= frames - over:
            mix = (t - (frames - over) + 1) / (over + 1)
            heat = heat * (1 - mix) + run[t - (frames - over)] * mix
        picture = np.dstack([np.interp(heat, HEAT, [c[i] for c in FIRE]) for i in range(3)] + [smooth(0.04, 0.44, heat) * fade])
        small = np.asarray(Image.fromarray((picture * 255 + 0.5).astype(np.uint8), "RGBA").resize((cell, cell), Image.LANCZOS)).copy()
        small[0, :, 3] = small[-1, :, 3] = small[:, 0, 3] = small[:, -1, 3] = 0
        r, c = divmod(t, COLS)
        sheet_out[r * cell:(r + 1) * cell, c * cell:(c + 1) * cell] = small
    Image.fromarray(sheet_out, "RGBA").save(os.path.join(OUT, "fire_sheet.png"), optimize=True)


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
    fire_sheet()
    sheet("explosion_sheet", explosion_frame)
    total = 0
    for name in sorted(os.listdir(OUT)):
        if name.endswith(".png"):
            total += os.path.getsize(os.path.join(OUT, name))
            print(f"{name}: {os.path.getsize(os.path.join(OUT, name))} bytes")
    print(f"total: {total} bytes")


if __name__ == "__main__":
    main()

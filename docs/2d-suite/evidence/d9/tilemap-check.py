"""Pixel checks on screenshots of the exported tests/fixtures/2d-suite-tilemap player.

usage: tilemap-check.py first.png second.png [fractional.png]
The first two are two runs at the fixture's 20 pixels per unit (960x540). The optional third is an export
with `orthographicSize 11.3`, where tile edges fall between pixels.
"""
import os, sys

_d4 = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'd4', 'player-check.py')
exec(open(_d4).read().split('def px')[0])  # read_png

def px(img, x, y):
    w, h, bpp, out = img
    o = (y*w + x) * bpp
    return tuple(out[o:o+3])

KINDS = {
    'green':   lambda r, g, b: g >= 150 and r <= 60 and b <= 80,
    'blue':    lambda r, g, b: b >= 190 and r <= 70 and g <= 110,
    'magenta': lambda r, g, b: r >= 180 and b >= 170 and g <= 60,
    'orange':  lambda r, g, b: r >= 190 and 130 <= g <= 190 and b <= 30,
    # The empty sky behind the map.
    'sky':     lambda r, g, b: r >= 110 and g >= r and b >= g,
}

def area(img, name, xs, ys, kind):
    bad = [(x, y, px(img, x, y)) for y in ys for x in xs if not KINDS[kind](*px(img, x, y))]
    count = len(xs) * len(ys)
    print(f'{name}: {count} pixels expected {kind}: {"PASS" if not bad else f"FAIL {len(bad)} e.g. {bad[:3]}"}')
    return not bad

def main(args):
    a, b = read_png(args[0]), read_png(args[1])
    assert (a[0], a[1]) == (960, 540)
    ok = bytes(a[3]) == bytes(b[3])
    print('two runs:', 'identical pixels PASS' if ok else 'differ FAIL')
    # World to screen: x = 480 + 20 wx, y = 270 - 20 wy.
    # Every pixel of each shape, so any seam between cells or chunks (x = -16, 0 and y = 0) fails.
    ok &= area(a, 'floor x -20..5, negative cells and chunk edges', range(80, 580), range(330, 370), 'green')
    ok &= area(a, 'floor x 7..20', range(620, 880), range(330, 370), 'green')
    ok &= area(a, 'column across chunk edge y 0', range(120, 140), range(210, 330), 'blue')
    ok &= area(a, 'block across chunk edges x 0 and y 0', range(460, 500), range(250, 290), 'blue')
    ok &= area(a, 'decor layer', range(240, 320), range(250, 270), 'magenta')
    ok &= area(a, 'slab lower half', range(760, 860), range(260, 270), 'orange')
    ok &= area(a, 'slab transparent upper half', range(760, 790), range(250, 260), 'sky')
    ok &= area(a, 'hole x 5..7', range(586, 620), range(330, 370), 'sky')
    ok &= area(a, 'empty cells above the floor', range(180, 240), range(290, 329), 'sky')
    ok &= area(a, 'below the floor', range(80, 880), range(371, 380), 'sky')
    ok &= area(a, 'left of the floor', range(70, 79), range(330, 370), 'sky')
    ok &= area(a, 'right of the floor', range(881, 890), range(330, 370), 'sky')
    if len(args) > 2:
        c = read_png(args[2])
        scale = 270 / 11.3
        sx = lambda wx: int(480 + scale * wx)
        sy = lambda wy: int(270 - scale * wy)
        rows = range(sy(-3) + 1, sy(-5))
        ok &= area(c, 'fractional scale floor left', range(sx(-20) + 2, sx(5) - 1), rows, 'green')
        ok &= area(c, 'fractional scale floor right', range(sx(7) + 2, sx(20) - 1), rows, 'green')
        ok &= area(c, 'fractional scale block', range(sx(-1) + 2, sx(1) - 1), range(sy(1) + 2, sy(-1) - 1), 'blue')
    print('RESULT', 'PASS' if ok else 'FAIL')
    return 0 if ok else 1

sys.exit(main(sys.argv[1:]))

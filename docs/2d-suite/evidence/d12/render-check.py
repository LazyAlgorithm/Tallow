#!/usr/bin/env python3
"""D12c: windowed captures of Scenes/MixedRender.tscene and its variants, with pixel checks.

Usage: render-check.py <engine-root> <new-or-empty-output-dir>   (needs a display and the Debug launcher)
The fixture is copied to <output-dir>/proj; each variant is a text edit of the one committed scene.
"""
import os, re, shutil, struct, subprocess, sys, zlib

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
PROJ = os.path.join(OUT, 'proj')
SCENE = os.path.join(PROJ, 'src', 'Scenes', 'MixedRender.tscene')
failures, checks = [], 0


def check(name, ok, detail=''):
    global checks
    checks += 1
    if not ok:
        failures.append(name)
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(detail) if detail else ''}")


def read_png(path):
    data = open(path, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n', path
    pos, idat = 8, b''
    while pos < len(data):
        n, = struct.unpack('>I', data[pos:pos + 4])
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b'IHDR':
            w, h, depth, ctype = struct.unpack('>IIBB', body[:10])
        elif kind == b'IDAT':
            idat += body
    assert depth == 8 and ctype in (2, 6), (depth, ctype)
    bpp = 4 if ctype == 6 else 3
    raw, stride = zlib.decompress(idat), w * bpp
    rows, prev, i = [], bytearray(stride), 0
    for _ in range(h):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                v = a
            elif f == 2:
                v = b
            elif f == 3:
                v = (a + b) // 2
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                v = a if pa <= pb and pa <= pc else b if pb <= pc else c
            else:
                v = 0
            line[x] = (line[x] + v) & 255
        rows.append([tuple(line[x * bpp:x * bpp + 3]) for x in range(w)])
        prev = line
    return rows


def edit_scene(base, edits):
    """edits: (object, None, field, value) sets 'active' or 'transform'; (object, component, field, value) sets a
    component field, or its 'enabled' flag."""
    head, *blocks = re.split(r'(?m)^(?=object )', base)
    for name, component, field, value in edits:
        i = next(i for i, b in enumerate(blocks) if f'name "{name}"' in b.split('\n')[0])
        lines = blocks[i].rstrip('\n').split('\n')
        if component is None:
            if field == 'active':
                lines[0] = re.sub(r'active \d', f'active {value}', lines[0])
            else:
                lines[1] = f'transform {value}'
        else:
            start = next(j for j, l in enumerate(lines) if l.startswith(f'component Tallow.{component} '))
            end = next((j for j in range(start + 1, len(lines)) if lines[j].startswith('component ')), len(lines))
            if field == 'enabled':
                lines[start] = f'component Tallow.{component} enabled {value}'
            else:
                at = next((j for j in range(start + 1, end) if lines[j].startswith(f'field {field} ')), None)
                if at is None:
                    lines.insert(end, f'field {field} {value}')
                else:
                    lines[at] = f'field {field} {value}'
        blocks[i] = '\n'.join(lines) + '\n'
    return head + ''.join(blocks)


def capture(name, size, edits=()):
    open(SCENE, 'w').write(edit_scene(BASE, edits))
    png, log = os.path.join(OUT, f'{name}-{size[0]}.png'), os.path.join(OUT, f'{name}-{size[0]}.log')
    cmd = [os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher'), '--game', '--project', PROJ,
           '--engine-root', ROOT, '--scene', 'Scenes/MixedRender.tscene', '--window-size', f'{size[0]}x{size[1]}',
           '--frames', '60', '--screenshot', png]
    with open(log, 'w') as f:
        code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=180).returncode
    text = open(log, errors='replace').read()
    label = f'{name} {size[0]}x{size[1]}'
    check(f'{label}: exit 0, no error line', code == 0 and '[error]' not in text, code)
    check(f'{label}: probe saw the authored pose unchanged and all four components', 'D12c render RESULT PASS' in text)
    img = read_png(png)
    check(f'{label}: capture size', (len(img[0]), len(img)) == size, (len(img[0]), len(img)))
    return img, text


def is_black(c): return max(c) <= 16
def is_red(c): return c[0] >= 170 and c[1] <= 90 and c[2] <= 90
def is_green(c): return c[1] >= 170 and c[0] <= 60 and c[2] <= 100
def is_gray(c): return min(c) >= 150 and max(c) - min(c) <= 30
def is_cube(c): return c[2] >= 170 and c[0] <= 60 and 30 <= c[1] <= 130
def is_glass(c): return 120 <= c[0] <= 210 and c[1] >= 120 and c[2] <= 80
def is_wall(c): return c[0] >= 120 and c[2] >= 120 and c[1] <= 60 and c[0] <= 215
def is_blue(c): return c[2] >= 170 and max(c[0], c[1]) <= 40
def is_yellow(c): return min(c[0], c[1]) >= 170 and c[2] <= 60
def is_cyan(c): return min(c[1], c[2]) >= 170 and c[0] <= 60
def is_magenta(c): return min(c[0], c[2]) >= 205 and c[1] <= 40


def at(img, label, x, y, predicate):
    """Checks one reference pixel (320x180 grid) at the capture's whole-number scale."""
    s = len(img[0]) // 320
    c = img[y * s + s // 2][x * s + s // 2]
    check(f'{label} at ({x},{y}) is {predicate.__name__[3:]}', predicate(c), c)


def count(img, predicate, x0=0, x1=None):
    return sum(1 for row in img for c in row[x0:x1] if predicate(c))


def box(img):
    """Bounds of everything that is not black: left, top, right, bottom (exclusive)."""
    xs = [x for row in img for x, c in enumerate(row) if not is_black(c)]
    ys = [y for y, row in enumerate(img) if any(not is_black(c) for c in row)]
    return (min(xs), min(ys), max(xs) + 1, max(ys) + 1) if xs else None


def close(a, b, tolerance=20): return max(abs(p - q) for p, q in zip(a, b)) <= tolerance


os.makedirs(OUT, exist_ok=True)
assert not os.path.exists(PROJ), f'{PROJ} already exists; use a new output directory'
shutil.copytree(os.path.join(ROOT, 'tests/fixtures/2d-suite-mixed'), PROJ,
                ignore=shutil.ignore_patterns('build', '.tallow-csharp'))
manifest = os.path.join(PROJ, 'project.tallow')
kept = [l for l in open(manifest).read().splitlines() if not l.startswith('engine ')]
open(manifest, 'w').write('\n'.join(kept + [f'engine = {ROOT}']) + '\n')
subprocess.run(['dotnet', os.path.join(ROOT, 'Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll'), '--project',
                PROJ, '--engine-root', ROOT], check=True, stdout=subprocess.DEVNULL)
BASE = open(SCENE).read()
source = read_png(os.path.join(PROJ, 'src/Textures/mixed.png'))
TW, TH = len(source[0]), len(source)
assert (TW, TH) == (100, 50)

SIZES = [(320, 180), (640, 360)]
SNAP_WARNING = 'has Snap On but its camera is not pixel-perfect'
SHADER_WARNING = 'cannot draw sprites; drawing the error sprite'
OTHERS = ['Glass', 'Wall', 'LayerWin', 'LayerLose', 'OrderWin', 'OrderLose', 'DepthWin', 'DepthLose', 'IdLose',
          'IdWin', 'ShaderError']
ACTOR_ALONE = [(n, None, 'active', 0) for n in OTHERS] + [('MixedActor', 'MeshRenderer', 'enabled', 0)]
SPRITES_ONLY = ('PixelCamera', 'Camera', 'renderMask', 2)
PERSPECTIVE = ('MeshCamera', None, 'active', 1)


def sprite_field(field, value): return ('MixedActor', 'SpriteRenderer', field, value)
def actor_at(x): return ('MixedActor', None, 'transform', f'{x} -0.25 2 0 0 0 1 1 1 1')
def camera_at(x): return ('PixelCamera', None, 'transform', f'{x} 0 -10 0 0 0 1 1 1 1')


# --- one camera that sees both renderer types: occlusion, pass policy, ties, shader diagnostic
both = {}
for size in SIZES:
    img, log = capture('both', size)
    both[size] = img
    L = f'both {size[0]}'
    at(img, f'{L}: opaque mesh hides the same entity\'s farther sprite', 150, 90, is_cube)
    at(img, f'{L}: sprite right of the cube', 170, 90, is_gray)
    at(img, f'{L}: sprite top-right block', 200, 70, is_green)
    at(img, f'{L}: sprite draws over a nearer transparent mesh', 190, 90, is_gray)
    at(img, f'{L}: that transparent mesh over background', 195, 57, is_glass)
    at(img, f'{L}: sprite in front of an opaque mesh', 205, 105, is_gray)
    at(img, f'{L}: that opaque mesh beside the sprite', 220, 105, is_wall)
    blend = img[117 * (size[0] // 320)][202 * (size[0] // 320)]
    check(f'{L}: transparent mesh blends over the opaque mesh', blend[0] >= 150 and 40 <= blend[1] and 40 <= blend[2], blend)
    at(img, f'{L}: layer beats order and depth', 40, 25, is_blue)
    at(img, f'{L}: order beats depth', 100, 25, is_green)
    at(img, f'{L}: nearer depth beats the higher ID', 230, 25, is_yellow)
    at(img, f'{L}: higher ID wins a full tie', 280, 25, is_cyan)
    check(f'{L}: no losing (red) sprite pixel shows', count(img, is_red) == 0, count(img, is_red))
    at(img, f'{L}: incompatible shader draws the error sprite', 270, 145, is_magenta)
    check(f'{L}: shader diagnostic logged exactly once', log.count(SHADER_WARNING) == 1, log.count(SHADER_WARNING))
    check(f'{L}: no snap diagnostic on a pixel-perfect camera', SNAP_WARNING not in log)
again, _ = capture('both-again', SIZES[1])
check('both 640: second run is pixel-identical', again == both[SIZES[1]])

# --- separate cameras, camera masks, renderer enable flags
size = SIZES[1]
img, _ = capture('sprites-only', size, [SPRITES_ONLY])
at(img, 'sprites-only: whole sprite, no mesh occlusion', 150, 90, is_gray)
at(img, 'sprites-only: sprite left strip', 115, 90, is_red)
at(img, 'sprites-only: no transparent mesh', 195, 57, is_black)
at(img, 'sprites-only: no opaque mesh', 220, 105, is_black)
check('sprites-only: no mesh pixel anywhere', count(img, is_cube) + count(img, is_wall) == 0)

meshes, log = capture('meshes-only-perspective', size, [('PixelCamera', None, 'active', 0), PERSPECTIVE])
check('perspective meshes-only: the actor cube is centred', is_cube(meshes[180][320]), meshes[180][320])
# Sprite colours only: the perspective sky is itself greyish.
sprite_pixels = sum(count(meshes, p) for p in (is_magenta, is_cyan, is_yellow, is_green, is_red))
check('perspective meshes-only: no sprite pixel anywhere', sprite_pixels == 0, sprite_pixels)
check('perspective meshes-only: no sprite diagnostic (sprites are not gathered)', SHADER_WARNING not in log)

img, _ = capture('overlay', size, [PERSPECTIVE, SPRITES_ONLY, ('PixelCamera', 'Camera', 'priority', 1),
                                   ('PixelCamera', 'Camera', 'clear', 1)])
at(img, 'overlay (depth cleared): sprite over the mesh view', 150, 90, is_gray)
at(img, 'overlay: sprite left strip', 115, 90, is_red)
check('overlay: the sprite covers the centred perspective cube', is_gray(img[180][320]) and is_cube(meshes[180][320]),
      img[180][320])
for x, y in [(10, 10), (320, 300), (430, 110)]:
    check(f'overlay: the mesh view stays outside the sprites at screen ({x},{y})',
          not is_black(img[y][x]) and close(img[y][x], meshes[y][x], 2), (img[y][x], meshes[y][x]))
at(img, 'overlay: error sprite', 270, 145, is_magenta)

ortho_meshes = [('MeshCamera', None, 'active', 1), ('MeshCamera', None, 'transform', '0 0 -10 0 0 0 1 1 1 1'),
                ('MeshCamera', 'Camera', 'orthographic', 1), ('MeshCamera', 'Camera', 'pixelPerfect', 1)]
img, _ = capture('composite-keep-depth', size, ortho_meshes + [
    SPRITES_ONLY, ('PixelCamera', 'Camera', 'priority', 1), ('PixelCamera', 'Camera', 'clear', 2)])
differ = sum(1 for a, b in zip(img, both[size]) for p, q in zip(a, b) if not close(p, q, 2))
check('mesh camera + kept-depth sprite overlay matches the single both-mask camera', differ == 0, f'{differ} pixels')

img, _ = capture('split-viewports', size, [
    PERSPECTIVE, ('MeshCamera', 'Camera', 'viewport', '0 0 0.5 1'), SPRITES_ONLY,
    ('PixelCamera', 'Camera', 'viewport', '0.5 0 0.5 1')])
left = sum(count(img, p, 0, 320) for p in (is_magenta, is_cyan, is_yellow, is_green, is_red))
right = sum(count(img, p, 320, None) for p in (is_cube, is_wall))
check('split: no sprite in the mesh viewport', left == 0, left)
check('split: no mesh in the sprite viewport', right == 0, right)
check('split: mesh viewport shows the cube', count(img, is_cube, 0, 320) > 1000)
check('split: sprite viewport shows the actor at 1x, centred', is_gray(img[90 + 90][320 + 150]), img[180][470])

img, _ = capture('sprite-disabled', size, [sprite_field('enabled', 0)])
at(img, 'sprite disabled: the mesh stays', 150, 90, is_cube)
at(img, 'sprite disabled: no actor sprite', 170, 90, is_black)
img, _ = capture('mesh-disabled', size, [('MixedActor', 'MeshRenderer', 'enabled', 0)])
at(img, 'mesh disabled: the sprite stays, uncovered', 150, 90, is_gray)
at(img, 'mesh disabled: sprite left strip', 115, 90, is_red)

# --- pixels and import at 320x180 (1x) and 640x360 (2x)
for size in SIZES:
    s = size[0] // 320
    W = f'{size[0]}'
    base, _ = capture('pixel', size, ACTOR_ALONE)
    # One screen colour per distinct source colour, read at a texel's own screen block.
    palette = {}
    for ty in range(TH):
        for tx in range(TW):
            palette.setdefault(source[ty][tx], base[(65 + ty) * s][(110 + tx) * s])
    check(f'pixel {W}: the source has three colours and they stay distinct on screen', len(palette) == 3 and
          all(not close(a, b, 60) for a in palette.values() for b in palette.values() if a != b), palette)

    def matches(img, left, top, flip_x=False, flip_y=False):
        """Screen pixels of the 100x50 texel block that are not their source texel's colour."""
        bad = 0
        for y in range(TH * s):
            ty = TH - 1 - y // s if flip_y else y // s
            for x in range(TW * s):
                tx = TW - 1 - x // s if flip_x else x // s
                bad += not close(img[top * s + y][left * s + x], palette[source[ty][tx]])
        return bad

    def exact(label, img, left, top, **flips):
        want = (left * s, top * s, (left + TW) * s, (top + TH) * s)
        check(f'pixel {W} {label}: covers exactly {TW * s}x{TH * s} at {want[:2]}', box(img) == want, box(img))
        if box(img) == want:
            bad = matches(img, left, top, **flips)
            check(f'pixel {W} {label}: every pixel is its own texel (nearest)', bad == 0, f'{bad} wrong')

    exact('bottom-left pivot', base, 110, 65)
    img, _ = capture('flip-x', size, ACTOR_ALONE + [sprite_field('flipX', 1)])
    exact('flip X', img, 110, 65, flip_x=True)
    img, _ = capture('flip-y', size, ACTOR_ALONE + [sprite_field('flipY', 1)])
    exact('flip Y', img, 110, 65, flip_y=True)
    img, _ = capture('pivot-centre', size, ACTOR_ALONE + [sprite_field('pivot', '0.5 0.5')])
    exact('centre pivot', img, 60, 90)
    img, _ = capture('camera-subpixel', size, ACTOR_ALONE + [camera_at(0.004)])
    check(f'pixel {W}: a 0.4-texel camera pan draws the same picture', img == base)
    img, _ = capture('camera-pixel', size, ACTOR_ALONE + [camera_at(0.006)])
    exact('0.6-texel camera pan moves one whole texel', img, 109, 65)
    img, _ = capture('actor-subpixel-snap', size, ACTOR_ALONE + [actor_at(-0.496)])
    check(f'pixel {W}: a snapped 0.4-texel actor offset draws the same picture', img == base)
    img, _ = capture('actor-subpixel-off', size, ACTOR_ALONE + [actor_at(-0.496), sprite_field('pixelSnapping', 1)])
    # MSAA turns an off-grid edge into partly covered pixels, so unsnapped geometry shows at both sizes.
    check(f'pixel {W}: the same offset with Snap Off changes the picture', img != base, box(img))
    smooth, _ = capture('smooth', size, ACTOR_ALONE + [sprite_field('textureFilter', 0)])
    mixed = matches(smooth, 110, 65)
    if s == 1:
        check('pixel 320: default filtering at 1x is exact too', mixed == 0, mixed)
    else:
        check('pixel 640: default filtering blends texel edges, so Point is effective', mixed > 0, f'{mixed} blended')

    # The cube samples the same picture with its own default filter while the sprite beside it stays nearest.
    shared, _ = capture('shared-source', size, [(n, None, 'active', 0) for n in OTHERS] + [
        ('MixedActor', 'MeshRenderer', 'color', '1 1 1 1'),
        ('MixedActor', 'MeshRenderer', 'texture', '"Textures/mixed.png"')])
    solid = list(palette.values())

    def blended(x0, x1, y0, y1):
        return sum(1 for y in range(y0 * s, y1 * s) for x in range(x0 * s, x1 * s)
                   if not any(close(shared[y][x], c) for c in solid))

    on_mesh, on_sprite = blended(62, 158, 67, 153), blended(160, 210, 65, 115)
    check(f'pixel {W}: the mesh sharing the source is filtered smoothly', on_mesh > 0, f'{on_mesh} blended')
    check(f'pixel {W}: the sprite sharing it stays nearest', on_sprite == 0, f'{on_sprite} blended')

    img, log = capture('perspective-snap', size, [('PixelCamera', None, 'active', 0), PERSPECTIVE,
                                                  ('MeshCamera', 'Camera', 'renderMask', 3), sprite_field('pixelSnapping', 2)])
    check(f'perspective {W}: Snap On is diagnosed once', log.count(SNAP_WARNING) == 1, log.count(SNAP_WARNING))
    check(f'perspective {W}: the sprite still draws', count(img, is_green) > 0)

open(SCENE, 'w').write(BASE)
print(f"D12c capture RESULT {'PASS' if not failures else 'FAIL'} checks={checks} failed={failures}")
sys.exit(1 if failures else 0)

#!/usr/bin/env python3
"""D12d: the sample content scene run with scripted input, headless and windowed, plus pixel checks.

Usage: content-check.py <engine-root> <new-or-empty-output-dir>   (needs a display and the Debug launcher)
The fixture is copied to <output-dir>/proj with sound volume 0; each variant is a text edit of the one committed
scene, Scenes/MixedContent.tscene.
"""
import os, re, shutil, struct, subprocess, sys, zlib

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
PROJ = os.path.join(OUT, 'proj')
SCENE = os.path.join(PROJ, 'src', 'Scenes', 'MixedContent.tscene')

# read_png and edit_scene are D12c's.
_shared = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'render-check.py')).read()
exec(_shared[_shared.index('def read_png'):_shared.index('def capture')])

failures, checks = [], 0


def check(name, ok, detail=''):
    global checks
    checks += 1
    if not ok:
        failures.append(name)
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(detail) if detail else ''}")


def run(name, frames, edits=(), scripted=False, window=True):
    open(SCENE, 'w').write(edit_scene(BASE, edits))
    png, log = os.path.join(OUT, f'{name}.png'), os.path.join(OUT, f'{name}.log')
    cmd = [os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher'), '--game', '--project', PROJ,
           '--engine-root', ROOT, '--scene', 'Scenes/MixedContent.tscene', '--fixed-step', '--frames', str(frames)]
    cmd += ['--window-size', '640x360', '--screenshot', png] if window else ['--headless']
    if scripted:
        cmd += ['--input-script', os.path.join(PROJ, 'src/mixed-content.input')]
    with open(log, 'w') as f:
        code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=180).returncode
    text = open(log, errors='replace').read()
    check(f'{name}: exit 0, no error or warning line', code == 0 and '[error]' not in text and '[warn' not in text, code)
    if scripted:
        for line in re.findall(r'(?m)^D12d .*$', text):
            print('    ' + line)
        check(f'{name}: hero and world checks', 'D12d world RESULT PASS' in text)
        check(f'{name}: skeletal puppet checks', 'D12d puppet' in text and
              re.search(r'D12d puppet .* RESULT PASS', text) is not None)
        want = 'D12d ui RESULT PASS' if window else 'D12d ui NOT-RUN'
        check(f'{name}: UI ' + ('click and both sounds' if window else 'is reported not run without a window'),
              want in text)
    if not window:
        return None
    img = read_png(png)
    check(f'{name}: capture size', (len(img[0]), len(img)) == (640, 360))
    return img


def is_ground(c): return c[1] >= 140 and c[0] <= 90 and c[2] <= 110
def is_underground(c): return c[2] >= 150 and c[0] <= 90 and c[1] <= 140
def is_orange(c): return c[0] >= 170 and 50 <= c[1] <= 140 and c[2] <= 50
def is_cyan(c): return c[0] <= 60 and c[1] >= 150 and c[2] >= 170
def is_red(c): return c[0] >= 170 and max(c[1], c[2]) <= 60
def is_lime(c): return c[1] >= 190 and max(c[0], c[2]) <= 60
def is_navy(c): return c[2] >= 170 and max(c[0], c[1]) <= 40


def area(img, x0, y0, x1, y1): return [img[y][x] for y in range(y0, y1) for x in range(x0, x1)]
def count(img, predicate, rect=(0, 0, 640, 360)): return sum(1 for c in area(img, *rect) if predicate(c))


def differ(a, b, rect, tolerance=12):
    return sum(1 for p, q in zip(area(a, *rect), area(b, *rect)) if max(abs(i - j) for i, j in zip(p, q)) > tolerance)


def centre(img, predicate):
    found = [(x, y) for y, row in enumerate(img) for x, c in enumerate(row) if predicate(c)]
    return tuple(round(sum(v) / len(found)) for v in zip(*found)) if found else None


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
assert BASE.count('field volume 0.3') >= 1
BASE = re.sub(r'(?m)^field volume .*$', 'field volume 0', BASE)

# The exported vector picture is what the sprite and the UI image both draw.
launcher = os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher')
art = os.path.join(PROJ, 'src/Art/badge.png')
before = open(art, 'rb').read()
exported = subprocess.run([launcher, '--image2d-export', os.path.join(PROJ, 'src/Art/badge.timage')],
                          capture_output=True, timeout=180)
check('vector document re-exports the committed PNG byte for byte',
      exported.returncode == 0 and open(art, 'rb').read() == before, exported.returncode)

run('headless', 450, scripted=True, window=False)
played = run('scripted', 450, scripted=True)
still = run('still', 60)

# --- vector-authored art: UI image at (16,16) and world sprite at (525,32), both 80x56 (half the 160x112 export)
badge = read_png(art)
UI, SPRITE = (16, 16, 96, 72), (525, 32, 605, 88)
# Sample points away from shape edges, in 80x56 picture coordinates.
points = [(x, y) for x in range(2, 78, 3) for y in range(2, 54, 3)
          if len({badge[j][i] for i in range(2 * x - 3, 2 * x + 5) for j in range(2 * y - 3, 2 * y + 5)}) == 1]
wrong = [(x, y) for x, y in points
         if max(abs(a - b) for a, b in zip(still[16 + y][16 + x], badge[2 * y][2 * x])) > 12]
colours = {badge[2 * y][2 * x] for x, y in points}
check('UI image shows the exported art', len(points) > 100 and len(colours) >= 4 and not wrong,
      f'{len(points)} points, {len(colours)} colours, {len(wrong)} wrong')
no_badge = run('no-badge', 60, [('Badge', None, 'active', 0)])
check('world sprite shows the exported art', differ(still, no_badge, SPRITE) > 3000, differ(still, no_badge, SPRITE))
check('UI image is independent of the world sprite', differ(still, no_badge, UI) == 0)

# --- tilemap
check('tilemap grass row', count(still, is_ground, (0, 308, 640, 328)) > 12000)
check('tilemap block row', count(still, is_underground, (0, 333, 640, 353)) > 12000)
no_map = run('no-tilemap', 60, [('Ground', 'Tilemap', 'enabled', 0)])
rows = (0, 308, 640, 353)
left_over = count(no_map, is_ground, rows) + count(no_map, is_underground, rows)
check('no tilemap, no tiles', left_over == 0, left_over)

# --- normal-mapped sprite: its shading depends on the map and on the light's side
HERO = (128, 242, 192, 304)
flat = run('flat-normal', 60, [('Hero', 'SpriteRenderer', 'normalMap', '""')])
left = run('lamp-left', 60, [('Lamp', None, 'transform', '-2.3 -0.25 -0.1 0 0 0 1 0.1 0.1 0.1')])
dark = run('lamp-off', 60, [('Lamp', 'Light2D', 'enabled', 0)])
check('normal map changes the lit sprite', differ(still, flat, HERO) > 400, differ(still, flat, HERO))
check('moving the lamp changes the normal-mapped shading', differ(still, left, HERO) > 400, differ(still, left, HERO))
check('the lamp lights the sprite', sum(map(sum, area(still, *HERO))) > sum(map(sum, area(dark, *HERO))) * 1.1)

# --- frame and skeletal animation, beside 3D meshes on the same scene
later = run('later', 75)
shut, opened = still[246][330], later[246][330]
check('frame animation shows its dark frame, then its light frame', max(shut) < 70 and min(opened) > 180, (shut, opened))
check('the mesh on the animated entity draws', is_cyan(still[290][330]), still[290][330])
check('the 3D crate draws', count(still, is_orange) > 300, count(still, is_orange))
for name, predicate in (('body', is_red), ('upper bone', is_lime), ('hand bone', is_navy)):
    check(f'skeleton {name} draws', count(still, predicate, (400, 150, 640, 308)) > 100)
a, b = centre(still, is_navy), centre(later, is_navy)
check('skeletal animation moves the hand', a and b and abs(a[0] - b[0]) + abs(a[1] - b[1]) >= 4, (a, b))

# --- shared UI and input: the scripted controller click changed the HUD, the scripted keys moved the hero
check('click changed the status text', differ(still, played, (14, 100, 100, 114), 40) > 20,
      differ(still, played, (14, 100, 100, 114), 40))
check('scripted keys moved the sprite', count(played, is_orange, (128, 270, 192, 308)) > 300 and
      differ(still, played, (226, 241, 290, 304)) > 2000)

open(SCENE, 'w').write(BASE)
print(f"D12d content RESULT {'PASS' if not failures else 'FAIL'} checks={checks} failed={failures}")
sys.exit(1 if failures else 0)

#!/usr/bin/env python3
"""D13: sprite batches, texture memory, 2D physics, 2D animation and image-editor canvas memory on this host.

Usage: profile.py <engine-root> <new-or-empty-output-dir>   (needs a display and a Release build)
Stress scenes are generated into a copy of tests/fixtures/2d-suite-mixed and run in the Release launcher with the
engine's own profiler (--profile-report). Writes <out>/profile.md and keeps every report and log beside it.
"""
import glob, os, re, shutil, subprocess, sys, tempfile, time

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
BUILD = os.path.join(ROOT, 'build/Release_Linux64/TallowLauncher/TallowLauncher')
TOOL = os.path.join(ROOT, 'Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll')
RECENT = os.path.expanduser('~/.local/share/Tallow/Editor/recent_projects.txt')
PROJECT = os.path.join(OUT, 'project')
FRAMES = 330  # the profiler keeps the last 300: bodies falling, stacking and settling are all in them


def run(name, cmd, timeout=900):
    log = os.path.join(OUT, name + '.log')
    with open(log, 'w') as f:
        code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout, cwd=ROOT,
                              env=dict(os.environ, TALLOW_ROOT=ROOT)).returncode
    if code != 0:
        raise SystemExit(f'{name} exited {code}; see {log}')
    return open(log, errors='replace').read()


HEADER = '''scene "D13 profile"
env dayNight 0
env bloom 0
env fogDensity 0
object 1 parent 0 active 1 name "Camera"
transform 0 0 -10 0 0 0 1 1 1 1
component Tallow.Camera enabled 1
field orthographic 1
field orthographicSize {size}
field nearClip 0.1
field farClip 100
'''


class Stage:
    def __init__(self, size):
        self.text, self.next = HEADER.format(size=size), 2

    def add(self, x, y, components, scale=1):
        self.text += (f'object {self.next} parent 0 active 1 name "P{self.next}"\n'
                      f'transform {x:.4f} {y:.4f} 0 0 0 0 1 {scale} {scale} {scale}\n{components}')
        self.next += 1


def sprite(texture, size=0.18):
    return (f'component Tallow.SpriteRenderer enabled 1\nfield texture "{texture}"\nfield size {size} {size}\n'
            'field textureFilter 0\nfield unlit 1\n')


def grid(count, columns, spacing):
    for i in range(count):
        yield i, (i % columns - (columns - 1) / 2) * spacing, (i // columns) * spacing


def sprites(count, textures):
    stage = Stage(11)
    names = ('Textures/mixed.png', 'Art/blink_open.png')
    for i, x, y in grid(count, 100, 0.2):
        stage.add(x, y - 10, sprite(names[i % textures]))
    return stage.text


def bodies(count):
    stage = Stage(8)
    solid = 'component Tallow.Rigidbody2D enabled 1\nfield bodyType {}\ncomponent Tallow.Collider2D enabled 1\n' \
            'field halfExtents {}\n'
    stage.add(0, -6, solid.format('Static', '7 0.25'))
    stage.add(-7, 0, solid.format('Static', '0.25 6'))
    stage.add(7, 0, solid.format('Static', '0.25 6'))
    for i, x, y in grid(count, 40, 0.3):
        stage.add(x + (i // 40 % 2) * 0.05, y - 5, sprite('Textures/mixed.png') + solid.format('Dynamic', '0.09 0.09'))
    return stage.text


def frames(count):
    stage = Stage(7)
    for i, x, y in grid(count, 40, 0.4):
        stage.add(x, y - 5, sprite('Art/blink_open.png', 0.35) +
                  'component Tallow.Animator2D enabled 1\nfield clips "Clips/idle.tanim2d"\n')
    return stage.text


def skeletons(count):
    stage = Stage(7)
    for i, x, y in grid(count, 20, 0.7):
        stage.add(x, y - 6, 'component Tallow.Skeleton2D enabled 1\nfield rig "Rigs/hero.trig2d"\n'
                  'component Tallow.Animator2D enabled 1\nfield clips "Motions/wave.tmotion2d"\n', scale=0.35)
    return stage.text


STAGES = [(f'sprites-1tex-{n}', sprites(n, 1)) for n in (100, 1000, 10000)] \
    + [(f'sprites-2tex-{n}', sprites(n, 2)) for n in (100, 1000, 10000)] \
    + [(f'bodies-{n}', bodies(n)) for n in (100, 400, 1000)] \
    + [(f'frame-animators-{n}', frames(n)) for n in (100, 1000)] \
    + [(f'skeletons-{n}', skeletons(n)) for n in (10, 100, 400)]


def marker(report, name):
    """A marker's average total ms per frame on the main thread."""
    row = re.search(rf'(?m)^\| {re.escape(name)} \| [^|]+\| [^|]+\| ([\d.]+) ms \|', report)
    return float(row.group(1)) if row else 0.0


def counter(report, name, column=3):
    """A counter's value: columns are first, lowest, average, highest, last."""
    row = re.search(rf'(?m)^- {re.escape(name)}(?: in [^:]+)?: (.+)$', report)
    return float(row.group(1).split(', ')[column - 1]) if row else 0.0


def gpu_pass(report, name):
    row = re.search(rf'(?m)^\| {re.escape(name)} \| ([\d.]+) ms \|', report)
    return float(row.group(1)) if row else 0.0


def stage_rows():
    rows = ['| scene | sprites | batches | vertices | 2D bodies | CPU frame ms (waits included) | Sprites.Gather ms |'
            ' Physics2D.Step ms | Animators2D ms | GPU Sprites ms | texture MiB | process MiB |',
            '|---|---|---|---|---|---|---|---|---|---|---|---|']
    for name, text in STAGES:
        open(os.path.join(PROJECT, 'src/Scenes/Profile.tscene'), 'w').write(text)
        report_path = os.path.join(OUT, name + '.report.txt')
        log = run(name, [BUILD, '--game', '--project', PROJECT, '--engine-root', ROOT, '--scene',
                         'Scenes/Profile.tscene', '--frames', str(FRAMES), '--profile-report', report_path])
        if re.search(r'(?m)^\[error\]', log):
            raise SystemExit(f'{name} logged an error')
        report = open(report_path).read()
        cpu = re.search(r'(?m)^\| CPU main thread \| ([\d.]+) ms', report)
        row = (name, f"{counter(report, 'Sprites'):.0f}", f"{counter(report, 'Sprite Batches'):.0f}",
               f"{counter(report, 'Sprite Vertices'):.0f}", f"{counter(report, '2D Bodies'):.0f}", cpu.group(1),
               f"{marker(report, 'Sprites.Gather'):.3f}", f"{marker(report, 'Physics2D.Step'):.3f}",
               f"{marker(report, 'Animators2D'):.3f}", f"{gpu_pass(report, 'Sprites'):.3f}",
               f"{counter(report, 'Texture Memory (GPU)', 4) / 1048576:.2f}",
               f"{counter(report, 'Process Memory', 4) / 1048576:.0f}")
        rows.append('| ' + ' | '.join(row) + ' |')
        print(rows[-1], flush=True)
    os.remove(os.path.join(PROJECT, 'src/Scenes/Profile.tscene'))
    return rows


def reference_canvas():
    """The D6 reference canvas as --image2d-test saves it, copied out before the test deletes it."""
    target = os.path.join(PROJECT, 'src/Art/reference.timage')
    pattern = os.path.join(tempfile.gettempdir(), 'tallow-d6a-*')
    existing = set(glob.glob(pattern))
    with open(os.path.join(OUT, 'image2d.log'), 'w') as log:
        process = subprocess.Popen([BUILD, '--game', '--project', PROJECT, '--engine-root', ROOT, '--headless',
                                    '--image2d-test'], stdout=log, stderr=subprocess.STDOUT, cwd=ROOT)
        while process.poll() is None:
            for folder in set(glob.glob(pattern)) - existing:
                # The export is written after the document, so the document is complete once it is there.
                if not os.path.exists(target) and os.path.exists(os.path.join(folder, 'reference.png')):
                    shutil.copy(os.path.join(folder, 'reference.timage'), target)
            time.sleep(0.02)
    if process.returncode != 0 or not os.path.exists(target):
        raise SystemExit(f'image2d-test exit {process.returncode}, canvas copied: {os.path.exists(target)}')
    lines = re.findall(r'(?m)^.*reference-canvas.*$', open(os.path.join(OUT, 'image2d.log')).read())
    return target, lines


def editor_rows():
    canvas, core = reference_canvas()
    rows = ['| editor state | peak RSS MiB | texture MiB | render target MiB | file MiB |', '|---|---|---|---|---|']
    for name, document in (('no image open', None), ('badge.timage', os.path.join(PROJECT, 'src/Art/badge.timage')),
                           ('D6 reference canvas', canvas)):
        slug = 'editor-' + name.replace(' ', '-')
        report_path = os.path.join(OUT, slug + '.report.txt')
        cmd = [BUILD, '--editor', '--project', PROJECT, '--scene', 'Scenes/MixedContent.tscene', '--frames', '400',
               '--profiler', '--profile-report', report_path] + (['--image-editor', document] if document else [])
        peak = 0
        with open(os.path.join(OUT, slug + '.log'), 'w') as log:
            process = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, cwd=ROOT,
                                       env=dict(os.environ, TALLOW_ROOT=ROOT))
            start = time.time()
            while process.poll() is None:
                try:
                    found = re.search(r'VmHWM:\s+(\d+)', open(f'/proc/{process.pid}/status').read())
                    peak = max(peak, int(found.group(1)) if found else 0)
                except OSError:
                    pass
                if time.time() - start > 600:
                    process.kill()
                time.sleep(0.05)
        if process.returncode != 0:
            raise SystemExit(f'{slug} exited {process.returncode}')
        report = open(report_path).read()
        size = f'{os.path.getsize(document) / 1048576:.2f}' if document else '-'
        rows.append(f"| {name} | {peak / 1024:.0f} | {counter(report, 'Texture Memory (GPU)', 4) / 1048576:.1f} | "
                    f"{counter(report, 'Render Target Memory (GPU)', 4) / 1048576:.1f} | {size} |")
        print(rows[-1], flush=True)
    os.remove(canvas)
    return core, rows


def benches():
    out = []
    game = [BUILD, '--game', '--project', PROJECT, '--engine-root', ROOT]
    for name, cmd in (('skin2d-bench', game + ['--headless', '--skin2d-bench']),
                      ('skin2d-bench-gpu', [sys.executable, 'tools/skin2d_bench.py', '--config', 'Release']),
                      ('vector-bench', game + ['--headless', '--image2d-vector-bench']),
                      ('vector-bench-gpu', game + ['--image2d-vector-bench', 'gpu'])):
        start = time.time()
        text = run(name, cmd, timeout=1800)
        tables = [l for l in text.splitlines() if l.startswith('|')]
        print(f'{name}: {time.time() - start:.0f}s, {len(tables)} table lines', flush=True)
        out += [f'### {name}', '', *tables, '']
    return out


os.makedirs(OUT, exist_ok=True)
assert not os.listdir(OUT), f'{OUT} is not empty; use a new output directory'
shutil.copytree(os.path.join(ROOT, 'tests/fixtures/2d-suite-mixed'), PROJECT,
                ignore=shutil.ignore_patterns('build', '.tallow-csharp'))
recent_before = open(RECENT).read().splitlines() if os.path.exists(RECENT) else []
try:
    run('build-scripts', ['dotnet', TOOL, '--project', PROJECT, '--engine-root', ROOT])
    stages = stage_rows()
    core, editor = editor_rows()
    bench = benches()
finally:
    if os.path.exists(RECENT):
        lines = open(RECENT).read().splitlines()
        kept = [l for l in lines if OUT not in l or l in recent_before]
        if kept != lines:
            open(RECENT, 'w').write(''.join(l + '\n' for l in kept))
open(os.path.join(OUT, 'profile.md'), 'w').write('\n'.join(
    ['## Stress scenes (Release, per-frame averages over the last 300 of 330 frames)', '', *stages, '',
     '## Image editor canvas memory', '', *editor, '', 'Document core (`--image2d-test`, headless):', '',
     '```', *core, '```', '', '## Benchmarks', '', *bench]) + '\n')
print('wrote', os.path.join(OUT, 'profile.md'))

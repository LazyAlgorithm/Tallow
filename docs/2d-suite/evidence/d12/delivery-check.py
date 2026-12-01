#!/usr/bin/env python3
"""D12e: the D12 scenes and the D1 3D scene as a source run, in editor Play, and as packed and loose Linux exports.

Usage: delivery-check.py <engine-root> <new-or-empty-output-dir>   (needs a display and the Debug launcher)
Build first, the Debug player included: the exporter reuses an existing one even when it is older than the engine.
    ./build.sh --config Debug && BeefBuild -workspace=Player -config=Debug -platform=Linux64
Both fixtures are copied to the output directory with sound volume 0. The editor's recent-projects entries for
the copies are removed afterwards.

Export block-compresses pictures by default, so a default export's pixels may differ from the source run's; the
count is printed, and packed and loose must be identical. A third "exact" packed export of the mixed fixture, with
`compression = 0` on every picture, must match the source capture.
"""
import os, re, shutil, struct, subprocess, sys, zlib

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
LAUNCHER = os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher')
TOOL = os.path.join(ROOT, 'Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll')
RECENT = os.path.expanduser('~/.local/share/Tallow/Editor/recent_projects.txt')
EXPECTED_ERROR = '[error] Shared physics pose preparation failed (OwnerUnavailable).'
UNSUPPORTED = '[warning] Networked 2D bodies are not supported'
SHADER = "[warning] Sprite 'ShaderError' uses material"  # D12c's diagnostic

# read_png is D12c's.
_shared = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'render-check.py')).read()
exec(_shared[_shared.index('def read_png'):_shared.index('def capture')])

# fixture, scene, frames, result lines that must appear, expected [error]/[warning] line starts
SCENES = [
    ('mixed', 'MixedAuto3D', 1200, [r'D12 mixed owner=Auto3D .*checks=15 failed=\[\] RESULT PASS'], []),
    ('mixed', 'MixedPlanarOwner', 1200, [r'D12 mixed owner=\S+ .*checks=15 failed=\[\] RESULT PASS'], []),
    ('mixed', 'MixedRuntime', 1500, [r'D12a runtime .*checks=170 failed=\[\] RESULT PASS',
                                     r'D12a isolation .*checks=168 failed=\[\] RESULT PASS'], [EXPECTED_ERROR]),
    ('mixed', 'MixedLifetime', 4000, [r'D12b lifetime RESULT PASS checks=267 failed=0'], [EXPECTED_ERROR]),
    ('mixed', 'MixedRender', 120, [r'D12c render RESULT PASS'], [SHADER]),
    ('mixed', 'MixedContent', 450, [r'D12d puppet .* RESULT PASS', r'D12d world RESULT PASS checks=13',
                                    r'D12d ui RESULT PASS checks=5'], []),
    ('mixed', 'MixedNetwork', 400, [r'D12e network RESULT PASS session=True .*support=Unsupported'], [UNSUPPORTED]),
    ('d1', 'Baseline3D', 1200, [r'D1 .*RESULT PASS'], []),
]
FIXTURES = {'mixed': ('2d-suite-mixed', 'SuiteMixed2D3D'), 'd1': ('2d-suite-baseline', 'SuiteBaseline3D')}
CAPTURED = ('MixedRender', 'MixedContent')

failures, checks = [], 0


def check(name, ok, detail=''):
    global checks
    checks += 1
    if not ok:
        failures.append(name)
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(detail) if detail else ''}", flush=True)


def run(log, cmd, timeout=300):
    with open(log, 'w') as f:
        code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout,
                              env=dict(os.environ, TALLOW_ROOT=ROOT)).returncode
    return code, open(log, errors='replace').read()


os.makedirs(OUT, exist_ok=True)
projects = {}
for key, (fixture, _) in FIXTURES.items():
    proj = projects[key] = os.path.join(OUT, f'proj-{key}')
    assert not os.path.exists(proj), f'{proj} already exists; use a new output directory'
    shutil.copytree(os.path.join(ROOT, 'tests/fixtures', fixture), proj,
                    ignore=shutil.ignore_patterns('build', '.tallow-csharp'))
    manifest = os.path.join(proj, 'project.tallow')
    kept = [l for l in open(manifest).read().splitlines() if not l.startswith('engine ')]
    open(manifest, 'w').write('\n'.join(kept) + '\n')
    for folder, _, files in os.walk(os.path.join(proj, 'src', 'Scenes')):
        for name in files:
            path = os.path.join(folder, name)
            text = open(path).read()
            open(path, 'w').write(re.sub(r'(?m)^field volume .*$', 'field volume 0', text))
    for mode, extra in (('packed', []), ('loose', ['--loose'])):
        out = os.path.join(OUT, f'{key}-{mode}')
        code, _ = run(os.path.join(OUT, f'export-{key}-{mode}.log'),
                      ['dotnet', TOOL, 'export', proj, '--output', out, '--platform', 'linux', '--config', 'Debug',
                       '--csharp-runtime', 'jit', '--engine-root', ROOT] + extra, timeout=900)
        packs = os.path.exists(os.path.join(out, 'game.tpak'))
        check(f'{key} {mode} export', code == 0 and packs == (mode == 'packed'), f'exit={code} tpak={packs}')
    if key == 'mixed':
        exact = proj + '-exact'
        shutil.copytree(proj, exact)
        for folder, _, files in os.walk(os.path.join(exact, 'src')):
            for name in files:
                if name.lower().endswith(('.png', '.jpg', '.jpeg', '.tga', '.bmp')):
                    settings = os.path.join(folder, name + '.import')
                    text = open(settings).read() if os.path.exists(settings) else ''
                    text, found = re.subn(r'(?m)^compression *=.*$', 'compression = 0', text)
                    open(settings, 'w').write(text if found else text + 'compression = 0\n')
        code, _ = run(os.path.join(OUT, f'export-{key}-exact.log'),
                      ['dotnet', TOOL, 'export', exact, '--output', os.path.join(OUT, f'{key}-exact'), '--platform',
                       'linux', '--config', 'Debug', '--csharp-runtime', 'jit', '--engine-root', ROOT], timeout=900)
        check(f'{key} exact (uncompressed) export', code == 0, f'exit={code}')
    # The source run and the editor need the gameplay assembly in the project.
    subprocess.run(['dotnet', TOOL, '--project', proj, '--engine-root', ROOT], check=True, stdout=subprocess.DEVNULL)

recent_before = open(RECENT).read().splitlines() if os.path.exists(RECENT) else []
try:
    for key, scene, frames, wanted, expected in SCENES:
        proj, name = projects[key], FIXTURES[key][1]
        scene_path = f'Scenes/{scene}.tscene'
        if not os.path.exists(os.path.join(proj, 'src', scene_path)):
            raise SystemExit(f'missing scene {scene_path}')
        scripted = ['--input-script', os.path.join(proj, 'src/mixed-content.input')] if scene == 'MixedContent' else []
        results, images = {}, {}
        modes = ('source', 'editor', 'packed', 'loose') + (('exact',) if scene in CAPTURED else ())
        for mode in modes:
            png = os.path.join(OUT, f'{scene}-{mode}.png')
            if mode == 'source':
                cmd = [LAUNCHER, '--game', '--project', proj, '--engine-root', ROOT]
            elif mode == 'editor':
                cmd = [LAUNCHER, '--editor', '--project', proj, '--play']
            else:
                folder = os.path.join(OUT, f'{key}-{mode}')
                cmd = [os.path.join(folder, name), '--game', folder]
            cmd += ['--scene', scene_path, '--fixed-step'] + scripted
            # Editor Play waits for a script compile, so it gets frames to spare.
            cmd += ['--frames', str(frames + (3000 if mode == 'editor' else 0))]
            if mode == 'editor':
                cmd += ['--screenshot', png]
            elif scene in CAPTURED:
                cmd += ['--window-size', '640x360', '--screenshot', png]
            else:
                cmd += ['--headless']
            code, text = run(os.path.join(OUT, f'{scene}-{mode}.log'), cmd)
            lines = [l for l in text.splitlines() if re.match(r'D(1|12[a-e]?) ', l)]
            problems = [l for l in text.splitlines() if l.startswith(('[error]', '[warn'))]
            results[mode] = lines
            for line in lines:
                if 'RESULT' in line:
                    print(f'    {mode}: {line}')
            check(f'{scene} {mode}: exit 0 and expected results',
                  code == 0 and all(re.search(w, text) for w in wanted) and not any(' FAIL' in l for l in lines),
                  f'exit={code}')
            check(f'{scene} {mode}: only the expected error and warning lines',
                  len(problems) == len(expected) and all(p.startswith(e) for p, e in zip(problems, expected)),
                  problems)
            if os.path.exists(png):
                images[mode] = read_png(png)
        for mode in modes[1:]:
            # Editor Play runs more frames, so only its tick total at destruction may differ.
            normal = (lambda lines: [re.sub(r'(lifecycle .* ticks=)\d+', r'\1N', l) for l in lines]) \
                if mode == 'editor' else (lambda lines: lines)
            expect, got = normal(results['source']), normal(results[mode])
            check(f'{scene} {mode}: same result lines as the source run ({len(expect)})',
                  got == expect, sorted(set(expect) ^ set(got))[:6])
        if scene in CAPTURED:
            check(f'{scene} editor: captured', 'editor' in images)
            check(f'{scene} packed and loose captures identical',
                  'packed' in images and images.get('packed') == images.get('loose'))
            for mode in ('packed', 'loose', 'exact'):
                a, b = images.get('source'), images.get(mode)
                changed = None
                if a and b and len(a) == len(b) and len(a[0]) == len(b[0]):
                    changed = sum(1 for p, q in zip(a, b) for c, d in zip(p, q)
                                  if max(abs(i - j) for i, j in zip(c, d)) > 2)
                if mode == 'exact':
                    check(f'{scene} exact: capture matches the source run', changed == 0, changed)
                else:
                    print(f'    {scene} {mode} (compressed pictures): {changed} pixels differ from the source run')
finally:
    if os.path.exists(RECENT):
        lines = open(RECENT).read().splitlines()
        kept = [l for l in lines if OUT not in l or l in recent_before]
        if kept != lines:
            open(RECENT, 'w').write('\n'.join(kept) + '\n')

print(f"D12e delivery RESULT {'PASS' if not failures else 'FAIL'} checks={checks} failed={failures}")
sys.exit(1 if failures else 0)

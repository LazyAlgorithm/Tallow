#!/usr/bin/env python3
"""D13: the 2D suite's focused tests, scene runs, resave round trips and Linux export checks in one run.

Usage: verify.py <engine-root> <new-or-empty-output-dir> [group ...]
Groups (default all, in this order): gates graphics tools scenes resave exports d12
`graphics`, `resave`, `exports` and `d12` need a display. Build first (see docs/2d-suite/evidence/d13/verification.md):
    ./build.sh --config Debug && BeefBuild -workspace=Player -config=Debug -platform=Linux64
    ./build.sh --config Release          # editor saves of revision 2 scenes need a current Release player
Fixtures are only ever run from copies in the output directory. The editor's recent-projects entries for the
copies are removed afterwards. Every command's output is kept there as <name>.log.
"""
import collections, os, re, shutil, subprocess, sys, time

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
GROUPS = sys.argv[3:] or ['gates', 'graphics', 'tools', 'scenes', 'resave', 'exports', 'd12']
LAUNCHER = os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher')
TOOL = os.path.join(ROOT, 'Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll')
RECENT = os.path.expanduser('~/.local/share/Tallow/Editor/recent_projects.txt')
EVIDENCE = os.path.join(ROOT, 'docs/2d-suite/evidence')
FIXTURES = ('2d-suite-baseline', '2d-suite-mixed', '2d-suite-sprite-player', '2d-suite-tilemap', '2d-skeleton',
            '2d-lit-sprites')

failures, checks = [], 0


def check(name, ok, detail=''):
    global checks
    checks += 1
    if not ok:
        failures.append(name)
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(detail) if detail else ''}", flush=True)


def run(name, cmd, timeout=600):
    """Runs a command with its output in <OUT>/<name>.log; returns (exit code or 'timeout', output)."""
    log = os.path.join(OUT, name + '.log')
    with open(log, 'w') as f:
        try:
            code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout, cwd=ROOT,
                                  env=dict(os.environ, TALLOW_ROOT=ROOT)).returncode
        except subprocess.TimeoutExpired:
            code = 'timeout'
    return code, open(log, errors='replace').read()


projects = {}


def project(fixture):
    """A copy of a fixture with its gameplay scripts built."""
    if fixture not in projects:
        path = projects[fixture] = os.path.join(OUT, 'proj-' + fixture)
        shutil.copytree(os.path.join(ROOT, 'tests/fixtures', fixture), path,
                        ignore=shutil.ignore_patterns('build', '.tallow-csharp'))
        manifest = os.path.join(path, 'project.tallow')
        kept = [l for l in open(manifest).read().splitlines() if not l.startswith('engine ')]
        open(manifest, 'w').write('\n'.join(kept) + '\n')
        code, _ = run(f'build-{fixture}', ['dotnet', TOOL, '--project', path, '--engine-root', ROOT], timeout=900)
        check(f'{fixture} script build', code == 0, f'exit={code}')
    return projects[fixture]


def launcher(fixture, *args):
    return [LAUNCHER, '--game', '--project', project(fixture), '--engine-root', ROOT, *args]


def verdict(text):
    lines = [l for l in text.splitlines() if re.search(r'\bPASS\b|\bFAIL\b|passed$', l)]
    return lines[-1][:150] if lines else ''


def gate(name, args, timeout=600):
    code, text = run(name, launcher('2d-suite-baseline', *args), timeout)
    ok = code == 0 and re.search(r'PASS\b|test: passed', text) and not re.search(r'\bFAIL\b', text)
    check(name, bool(ok), f'exit={code} :: {verdict(text)}')
    return text


def gates():
    for name in ('render2d', 'image2d', 'tilemap', 'tileset', 'tilemap-editor', 'sprite-asset', 'sprite-atlas',
                 'sprite-reference', 'sprite-editor', 'animator2d', 'motion2d', 'skeleton2d', 'skin2d',
                 'animation2d-editor', 'motion2d-editor', 'rig2d-editor', 'quality', 'daynight', 'daynight-net'):
        gate(name, ['--headless', f'--{name}-test'])
    gate('cloud-settings', ['--headless', '--cloud-test', 'settings'])
    gate('cloud-network', ['--headless', '--cloud-test', 'network'])
    # Repeated: its two exit-time crashes (fixed in D13) did not happen on every run.
    results = []
    for index in range(10):
        code, text = run(f'physics2d-{index}', launcher('2d-suite-baseline', '--headless', '--physics2d-test'))
        results.append((code, len(re.findall(r'RESULT PASS', text)), len(re.findall(r'\bFAIL\b', text))))
    check('physics2d x10', all(r == (0, results[0][1], 0) and r[1] > 0 for r in results),
          f'(exit, passes, fails)={sorted(set(results), key=str)}')


def graphics():
    for name in ('sky', 'volume', 'lighting', 'temporal', 'integration', 'quality', 'fallback'):
        gate(f'cloud-{name}', ['--cloud-test', name])
    for name in ('textures', 'geometry', 'vt'):
        gate(f'streaming-{name}', ['--streaming-test', name])
    for name in ('gpu-driven', 'sky', 'skybox', 'vfog'):
        gate(f'{name}-graphics', [f'--{name}-test'])
    gate('sprite-light', ['--sprite-light-test', project('2d-lit-sprites')])
    gate('normalmap-render', ['--normalmap-render-test', os.path.join(OUT, 'normalmap.png')])


def tools():
    # Web exports and engine packages generate C# bindings from the checked-in manifest, desktop builds from the one
    # the build dumps; a stale checked-in copy breaks every web export.
    dumped, kept = (os.path.join(ROOT, p) for p in ('build/csharp-api-manifest.tsv',
                                                    'Managed/Tallow.BindingGen/csharp-api-manifest.tsv'))
    check('checked-in C# API manifest matches the build', open(dumped, 'rb').read() == open(kept, 'rb').read())
    catalog = os.path.join(OUT, 'component-catalog.tsv')
    code, _ = run('component-catalog', [LAUNCHER, '--write-component-catalog', catalog])
    check('component catalog dump', code == 0, f'exit={code}')
    code, text = run('csharp-components', [sys.executable, 'tools/gen_csharp_components.py', catalog, '--check'])
    check('generated C# component handles are current', code == 0, f'exit={code} :: {text.strip()[-150:]}')
    for name, args in (('atomic_scene_save', []), ('engine_data_version', []), ('physics2d_surface', ['--sanitize']),
                       ('physics_contact_probe', []), ('physics_contact_stream', []), ('physics_motion', [])):
        code, text = run(f'tool-{name}', [sys.executable, f'tools/test_{name}.py', *args], timeout=1800)
        skipped = [l for l in text.splitlines() if 'SKIP' in l]
        check(f'test_{name}.py', code == 0 and not re.search(r'\bFAIL\b', text),
              f'exit={code}' + (f' :: {skipped[0]}' if skipped else ''))
    code, text = run('d8-metadata', [sys.executable, os.path.join(EVIDENCE, 'd8/metadata-gate.py')], timeout=900)
    check('d8 texture metadata export gate', code == 0, f'exit={code} :: {verdict(text)}')


# fixture, scene, frames, result patterns
SCENES = [
    ('2d-suite-baseline', 'Baseline3D', 9000, [r'D1 .*y=0\.4800.*RESULT PASS|D1 RESULT PASS y=0\.4800',
                                               r'D3b5 managed-authoring RESULT PASS']),
    ('2d-suite-baseline', 'Callbacks2D', 9000, [r'D3c managed RESULT PASS']),
    ('2d-suite-baseline', 'Playable2D', 9000, [r'D5g playable RESULT PASS enter=1 tick=56 other=Ground x=BF800000 y=C00CCE3E']),
    ('2d-suite-baseline', 'Animator2DEvents', 900, [r'D10 managed RESULT PASS']),
    ('2d-suite-baseline', 'Skeleton2DPosing', 900, [r'RESULT PASS']),
    ('2d-skeleton', 'Skeleton', 120, []),
    ('2d-skeleton', 'Animated', 120, []),
    ('2d-skeleton', 'Bend', 120, []),
    ('2d-lit-sprites', 'Lit', 120, []),
]


def scenes():
    for fixture, scene, frames, wanted in SCENES:
        code, text = run(f'scene-{scene}', launcher(fixture, '--scene', f'Scenes/{scene}.tscene', '--headless',
                                                     '--frames', str(frames)))
        missing = [w for w in wanted if not re.search(w, text)]
        bad = re.findall(r'(?m)^\[error\].*|.*\bFAIL\b.*', text)
        check(f'scene {fixture}/{scene}', code == 0 and not missing and not bad,
              f'exit={code}' + (f' missing={missing}' if missing else '') + (f' bad={bad[:2]}' if bad else ''))


def normalized(line):
    """A scene line with quoting and number spelling removed, which a resave may change."""
    words = []
    for word in line.split():
        word = word.strip('"')
        try:
            word = f'{float(word):.6g}'
        except ValueError:
            pass
        words.append(word)
    return ' '.join(words)


def absent(original, saved):
    """Authored lines with no counterpart after a save. A numeric enum may come back as its name, and the editor
    adds default settings but leaves out a default-off day/night line."""
    have = collections.Counter(normalized(l) for l in saved.splitlines() if l.strip())
    lost = collections.Counter(normalized(l) for l in original.splitlines() if l.strip()) - have
    del lost['env dayNight 0']
    for line in list(lost):
        words = line.split()
        if words[0] == 'field' and len(words) == 3 and words[2].isdigit() \
                and any(re.fullmatch(rf'field {re.escape(words[1])} [A-Za-z_]\w*', l) for l in have):
            del lost[line]
    return list(lost)


def resave():
    """Every fixture scene, saved three times by the editor. Nothing authored may be lost, the second save may only
    reorder the first one's lines (component blocks follow the process's type registration order), and the third
    must be byte-identical to the second."""
    for fixture in FIXTURES:
        base = project(fixture)
        copy = base + '-resave'
        shutil.copytree(base, copy)
        folder = os.path.join(copy, 'src', 'Scenes')
        for name in sorted(os.listdir(folder)):
            if not name.endswith('.tscene'):
                continue
            path = os.path.join(folder, name)
            original, saves, problems = open(path).read(), [], []
            for attempt in (1, 2, 3):
                os.utime(path, (0, 0))
                code, _ = run(f'resave-{fixture}-{name[:-7]}-{attempt}',
                              [LAUNCHER, '--editor', '--project', copy, '--scene', f'Scenes/{name}', '--save-scene',
                               '--frames', '200'])
                if code != 0:
                    problems.append(f'save {attempt} exit={code}')
                if os.path.getmtime(path) == 0:
                    problems.append(f'save {attempt} did not write')
                saves.append(open(path).read())
            reordered = saves[0] != saves[1]
            if collections.Counter(saves[0].splitlines()) != collections.Counter(saves[1].splitlines()):
                problems.append('second save changes lines')
            if saves[1] != saves[2]:
                problems.append('third save differs from second')
            lost = absent(original, saves[2])
            if lost:
                problems.append(f'{len(lost)} authored lines absent, e.g. {lost[:3]}')
            check(f'resave {fixture}/{name}', not problems,
                  '; '.join(problems) or ('component order changed once' if reordered else ''))
        # The resaved scenes behave as the originals did.
        for scene_fixture, scene, frames, wanted in SCENES:
            if scene_fixture != fixture or not wanted:
                continue
            code, text = run(f'resaved-run-{scene}-{fixture}', [LAUNCHER, '--game', '--project', copy,
                             '--engine-root', ROOT, '--scene', f'Scenes/{scene}.tscene', '--headless', '--frames',
                             str(frames)])
            check(f'resaved scene run {scene}', code == 0 and all(re.search(w, text) for w in wanted), f'exit={code}')


def export(fixture, name, extra=()):
    out = os.path.join(OUT, name)
    code, _ = run('export-' + name, ['dotnet', TOOL, 'export', project(fixture), '--output', out, '--platform',
                  'linux', '--config', 'Debug', '--csharp-runtime', 'jit', '--engine-root', ROOT, *extra], timeout=900)
    check(f'export {name}', code == 0, f'exit={code}')
    executables = [f for f in os.listdir(out) if os.access(os.path.join(out, f), os.X_OK)
                   and os.path.isfile(os.path.join(out, f)) and '.' not in f] if os.path.isdir(out) else []
    exe = [f for f in executables if f.lower() not in ('createdump',)]
    return out, os.path.join(out, exe[0]) if exe else os.path.join(out, 'missing-player')


def player(name, folder, exe, *args, wanted=()):
    code, text = run(name, [exe, '--game', folder, *args])
    missing = [w for w in wanted if not re.search(w, text)]
    check(name, code == 0 and not missing and not re.search(r'\bFAIL\b', text),
          f'exit={code}' + (f' missing={missing}' if missing else ''))


def script(name, path, *args):
    code, text = run(name, [sys.executable, os.path.join(EVIDENCE, path), *args], timeout=3600)
    check(name, code == 0 and not re.search(r'(?m)^FAIL|RESULT FAIL', text), f'exit={code} :: {verdict(text)}')


def exports():
    png = lambda name: os.path.join(OUT, name + '.png')
    folder, exe = export('2d-suite-sprite-player', 'sprite-player')
    player('sprite-player headless', folder, exe, '--headless', '--frames', '120')
    player('sprite-player render2d', folder, exe, '--render2d-test', wanted=[r'RESULT PASS'])
    for run_name in ('player-1', 'player-2'):
        player(run_name, folder, exe, '--frames', '60', '--screenshot', png(run_name))
    script('d4 player pixels', 'd4/player-check.py', png('player-1'), png('player-2'))

    tile = r'D9a RESULT PASS .* bits=41714A90'
    folder, exe = export('2d-suite-tilemap', 'tilemap')
    player('tilemap headless', folder, exe, '--headless', '--frames', '40000', wanted=[tile])
    for run_name in ('tilemap-1', 'tilemap-2'):
        player(run_name, folder, exe, '--frames', '900', '--screenshot', png(run_name))
    scene = os.path.join(project('2d-suite-tilemap'), 'src/Scenes/Tilemap.tscene')
    authored = open(scene).read()
    fractional, count = re.subn(r'(?m)^(\s*field orthographicSize ).*$', r'\g<1>11.3', authored)
    check('tilemap fractional variant', count == 1, f'replaced={count}')
    open(scene, 'w').write(fractional)
    folder, exe = export('2d-suite-tilemap', 'tilemap-fractional')
    open(scene, 'w').write(authored)
    player('tilemap-fractional', folder, exe, '--frames', '900', '--screenshot', png('tilemap-fractional'))
    script('d9 tilemap pixels', 'd9/tilemap-check.py', png('tilemap-1'), png('tilemap-2'), png('tilemap-fractional'))

    for mode, extra in (('packed', []), ('loose', ['--loose'])):
        folder, exe = export('2d-skeleton', f'skeleton-{mode}', extra)
        player(f'skeleton {mode}', folder, exe, '--frames', '120', '--screenshot', png(f'skeleton-{mode}'))
        folder, exe = export('2d-lit-sprites', f'lit-{mode}', extra)
        player(f'lit-sprites {mode}', folder, exe, '--frames', '120', '--screenshot', png(f'lit-{mode}'))
    for name, a, b in (('skeleton packed = loose pixels', 'skeleton-packed', 'skeleton-loose'),
                       ('lit packed = loose pixels', 'lit-packed', 'lit-loose'),
                       ('skeleton = D11 capture pixels', 'skeleton-packed', None)):
        other = png(b) if b else os.path.join(EVIDENCE, 'd11/packed-player.png')
        try:
            count = differing(png(a), other)
            check(name, count == 0, f'differing pixels={count}')
        except Exception as error:
            check(name, False, error)

    # Reimport: a second export from a fresh copy with no cooked data must produce the same package.
    for fixture, first in (('2d-skeleton', 'skeleton-packed'), ('2d-suite-tilemap', 'tilemap'),
                           ('2d-lit-sprites', 'lit-packed')):
        del projects[fixture]
        shutil.rmtree(os.path.join(OUT, 'proj-' + fixture))
        folder, _ = export(fixture, first + '-again')
        a, b = (open(os.path.join(d, 'game.tpak'), 'rb').read() for d in (os.path.join(OUT, first), folder))
        check(f'{fixture} clean re-export, same game.tpak', a == b, f'bytes={len(a)}/{len(b)}')


def differing(a, b):
    """Pixels of two captures differing by more than 2 in any channel (D4's PNG reader)."""
    names = {'struct': __import__('struct'), 'zlib': __import__('zlib')}
    exec(open(os.path.join(EVIDENCE, 'd4/player-check.py')).read().split('def px')[0], names)
    first, second = names['read_png'](a), names['read_png'](b)
    assert first[:2] == second[:2], f'sizes {first[:2]} and {second[:2]}'
    step_a, step_b = first[2], second[2]
    return sum(1 for i in range(first[0] * first[1])
               if any(abs(first[3][i * step_a + c] - second[3][i * step_b + c]) > 2 for c in range(3)))


def d12():
    for name, path in (('d12 content', 'd12/content-check.py'), ('d12 render', 'd12/render-check.py'),
                       ('d12 delivery', 'd12/delivery-check.py'), ('d12 network', 'd12/network-check.py')):
        script(name, path, ROOT, os.path.join(OUT, name.replace(' ', '-')))
    for scene, frames, wanted in (('MixedLifetime', 9000, r'D12b lifetime RESULT PASS checks=267 failed=0'),):
        code, text = run(f'scene-{scene}', launcher('2d-suite-mixed', '--scene', f'Scenes/{scene}.tscene',
                                                     '--headless', '--frames', str(frames)))
        check(f'scene {scene}', code == 0 and re.search(wanted, text), f'exit={code}')
    copy = project('2d-suite-mixed') + '-lifetime'
    shutil.copytree(project('2d-suite-mixed'), copy)
    code, text = run('editor-lifetime', [LAUNCHER, '--editor', '--project', copy, '--scene',
                     'Scenes/MixedLifetime.tscene', '--mixed-lifetime-check', '--frames', '3000'])
    check('editor mixed lifetime', code == 0 and re.search(r'D12b editor RESULT PASS checks=58 failed=0', text),
          f'exit={code}')


os.makedirs(OUT, exist_ok=True)
assert not os.listdir(OUT), f'{OUT} is not empty; use a new output directory'
recent_before = open(RECENT).read().splitlines() if os.path.exists(RECENT) else []
try:
    for group in GROUPS:
        start = time.time()
        print(f'== {group}', flush=True)
        globals()[group]()
        print(f'== {group} done in {time.time() - start:.0f}s', flush=True)
finally:
    if os.path.exists(RECENT):
        lines = open(RECENT).read().splitlines()
        kept = [l for l in lines if OUT not in l or l in recent_before]
        if kept != lines:
            open(RECENT, 'w').write(''.join(l + '\n' for l in kept))
print(f"D13 verify RESULT {'PASS' if not failures else 'FAIL'} checks={checks} failed={failures}")
sys.exit(1 if failures else 0)

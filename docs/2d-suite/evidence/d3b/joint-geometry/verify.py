"""Run from the suite root after the joint-geometry checkpoint tests."""
from pathlib import Path
import collections
import hashlib
import re
import subprocess

root = Path.cwd()
ev = root / 'docs/2d-suite/evidence/d3b/joint-geometry'
checks = 0

def check(ok, label):
    global checks
    assert ok, label
    checks += 1
    print('PASS', label)

def git(*args):
    return subprocess.check_output(['git', *args])

def gates(path):
    return collections.Counter(line for line in path.read_text().splitlines() if 'RESULT PASS' in line)

check(git('branch', '--show-current').decode().strip() == 'feature/2d-suite', 'branch')
check(root == Path('/home/zerker24/GitWorktrees/tallow-2d-suite'), 'intended worktree')
for pin in ['5ff2f02326d7a7eefa2e4d76b2f9fffceb408896', 'fcaf20f1ce88623f328c5069d5b03cd323560142']:
    check(subprocess.call(['git', 'merge-base', '--is-ancestor', pin, 'HEAD']) == 0, 'ancestry ' + pin)
check('worktree ' + str(root) + '\n' in git('worktree', 'list', '--porcelain').decode(), 'worktree registration')
for new, old in [('scene-test.txt', 'scene-test.txt'), ('packed-scene-test.txt', 'packed-scene-test.txt')]:
    text = (ev / new).read_text()
    check('FAIL' not in text, 'no failures ' + new)
    current = gates(ev / new)
    for gate, count in gates(ev.parent / 'joint-motion' / old).items():
        check(current[gate] >= count, new + ': prior ' + gate)
    check('D3b joint-geometry RESULT PASS' in text, 'new geometry gate ' + new)
    check('D3a RESULT PASS' in text, 'final conformance gate ' + new)
check('D3b joint-geometry RESULT FAIL' in (ev / 'scene-regression.txt').read_text(), 'regression reproduced')
check((ev / 'scene-regression.txt').read_text().count('FAIL: D3b joint-ownership: changed endpoint/ancestor geometry') == 20, '20 stale geometry regressions')
for name in ['baseline-headless.txt', 'packed-baseline.txt']:
    text = (ev / name).read_text()
    check('D1 RESULT PASS y=0.4800 contact=True enter=True exit=True ray=True hierarchy=True starts=1' in text and 'D1 DESTROY' in text, '3D baseline ' + name)
check('Generated 731 native/C# bindings (ABI 7d53a43cda9c2060)' in (ev / 'engine-build-final.txt').read_text(), 'binding ABI/generation')
for name in ['build-regression.txt', 'engine-build.txt', 'engine-build-final.txt', 'player-build.txt']:
    check('ERROR(' not in (ev / name).read_text() and 'FAILED' not in (ev / name).read_text(), 'build diagnostics ' + name)
check('Build succeeded.' in (ev / 'exporter-build.txt').read_text(), 'exporter build')
check('Linux player packaged at ' in (ev / 'export-packed.txt').read_text(), 'Linux packed export')
for name in git('ls-files', 'tests/fixtures/2d-suite-baseline/').decode().splitlines():
    check((root / name).read_bytes() == git('show', 'fcaf20f1:' + name), 'baseline bytes ' + name)
source = subprocess.check_output(['git', '-C', '/home/zerker24/GitWorktrees/tallow-dev', 'diff', '--binary'])
check(hashlib.sha256(source).hexdigest() == '6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d', 'source worktree preserved')
roadmap = Path('/home/zerker24/Desktop/Tallow 2D Suite Progress.md').read_bytes()
before = Path('/tmp/tallow-d3b-joint-geometry-roadmap-before.md').read_bytes()
check(roadmap.startswith(before), 'roadmap append only')
check([x for x in roadmap.splitlines() if x.startswith(b'- [')] == [x for x in before.splitlines() if x.startswith(b'- [')], 'all checklist lines identical')
check(b'\n- D3b blocked \xe2\x80\x94 ' in roadmap[len(before):], 'required blocked entry')
for doc in [ev.parent / 'joint-geometry.md', root / 'ARCHITECTURE.md']:
    for target in re.findall(r'\]\(([^)]+)\)', doc.read_text()):
        if '://' in target or target.startswith('#'):
            continue
        check((doc.parent / target.split('#')[0]).exists(), 'evidence link ' + target)
for args in [('diff', '--check'), ('diff', '--cached', '--check')]:
    check(subprocess.call(['git', *args]) == 0, ' '.join(args))
print(f'{checks} verification checks PASS')

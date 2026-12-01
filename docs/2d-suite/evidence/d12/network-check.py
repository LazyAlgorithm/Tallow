#!/usr/bin/env python3
"""D12e: networked 2D bodies report that they are unsupported, over a real host/client pair on this machine.

Usage: network-check.py <engine-root> <new-or-empty-output-dir>   (needs the Debug launcher; headless)
"""
import os, re, shutil, subprocess, sys, time

ROOT, OUT = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
PROJ = os.path.join(OUT, 'proj')
SCENE = os.path.join(PROJ, 'src', 'Scenes', 'MixedNetwork.tscene')
LAUNCHER = os.path.join(ROOT, 'build/Debug_Linux64/TallowLauncher/TallowLauncher')
UNSUPPORTED = 'Networked 2D bodies are not supported'
REFUSED = 'Lockstep cannot include 2D bodies'
failures, checks = [], 0


def check(name, ok, detail=''):
    global checks
    checks += 1
    if not ok:
        failures.append(name)
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(detail) if detail else ''}")


def start(name, frames, *extra):
    log = os.path.join(OUT, f'{name}.log')
    cmd = [LAUNCHER, '--game', '--project', PROJ, '--engine-root', ROOT, '--scene', 'Scenes/MixedNetwork.tscene',
           '--headless', '--frames', str(frames), *extra]
    return subprocess.Popen(cmd, stdout=open(log, 'w'), stderr=subprocess.STDOUT), log


def finish(name, running):
    process, log = running
    code = process.wait(timeout=180)
    text = open(log, errors='replace').read()
    for line in re.findall(r'(?m)^D12e .*$', text):
        print('    ' + line)
    return code, text


def session_checks(name, code, text):
    check(f'{name}: exit 0 and probe pass in a session', code == 0 and 'D12e network RESULT PASS session=True' in text, code)
    check(f'{name}: support reported Unsupported', 'support=Unsupported' in text)
    check(f'{name}: one unsupported warning', text.count(UNSUPPORTED) == 1, text.count(UNSUPPORTED))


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
SESSION = 'component Tallow.NetworkSession enabled 1\nfield mode 2\nfield port 47231\nfield playerPrefab ""\n'
assert BASE.count(SESSION) == 1

# A dedicated server and one client. The client's statistics count the bodies it predicts: the 3D peer only,
# never the object that also has a Rigidbody2D.
server = start('server', 16000, '--server')
time.sleep(3)
client = start('client', 7000, '--connect', '127.0.0.1', '--netstats')
code, text = finish('client', client)
session_checks('client', code, text)
check('client: connected', 'connected=True' in text)
predicted = [int(n) for n in re.findall(r'netstats client: .*?, (\d+) bodies predicted', text)]
check('client: predicts the 3D peer and not the mixed object', predicted and max(predicted) == 1, predicted[-5:])
session_checks('server', *finish('server', server))

open(SCENE, 'w').write(BASE.replace(SESSION, SESSION + 'field lockstep 1\n'))
code, text = finish('lockstep', start('lockstep', 6000))
session_checks('lockstep', code, text)
check('lockstep: refused with a reason', text.count(REFUSED) == 1, text.count(REFUSED))

open(SCENE, 'w').write(BASE.replace(SESSION, ''))
code, text = finish('offline', start('offline', 6000))
check('offline: exit 0, NoSession, no network message', code == 0 and 'D12e network RESULT PASS session=False' in text
      and 'support=NoSession' in text and UNSUPPORTED not in text and REFUSED not in text, code)

print(f"D12e network RESULT {'PASS' if not failures else 'FAIL'} checks={checks} failed={failures}")
sys.exit(1 if failures else 0)

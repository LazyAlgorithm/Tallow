#!/usr/bin/env python3
"""Build/run the isolated D3 spike; never modifies an existing Rapier checkout.

Example: python3 tools/spike_rapier2d.py --source ~/rapier-src
Without --source, clones upstream. --sanitize instruments the C++ bridge and
fixture with ASan/UBSan and enables leak checks (Rust archive is not instrumented).
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / 'tests/spikes/rapier2d'


def run(args, **kwargs):
    print('+', subprocess.list2cmdline([str(a) for a in args]), flush=True)
    subprocess.run([str(a) for a in args], check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', default='https://github.com/dimforge/rapier',
                        help='read-only clone source; HEAD and local edits are not changed')
    parser.add_argument('--sanitize', action='store_true')
    args = parser.parse_args()
    pin = next(line.split()[1] for line in (ROOT / 'third_party/rapier/VERSION').read_text().splitlines()
               if line.startswith('commit '))
    source = ROOT / 'build/d3-rapier-source'
    build = ROOT / 'build/d3-rapier'
    build.mkdir(parents=True, exist_ok=True)
    if not source.exists():
        run(['git', 'clone', '--no-hardlinks', '--no-checkout', args.source, source])
        run(['git', '-C', source, 'checkout', '--detach', pin])
    head = subprocess.check_output(['git', '-C', source, 'rev-parse', 'HEAD'], text=True).strip()
    if head != pin:
        raise SystemExit(f'Isolated cache at {head}; expected {pin}. Use a fresh build/d3-rapier-source.')
    patch = ROOT / 'third_party/rapier/bindings-changes/0001-query-refresh-and-contact-summaries.patch'
    if subprocess.run(['git', '-C', source, 'apply', '--reverse', '--check', patch],
                      capture_output=True).returncode:
        run(['git', '-C', source, 'apply', patch])
    shutil.copyfile(FIXTURE / 'Cargo.lock', source / 'Cargo.lock')
    run(['cmake', '-S', source / 'bindings/c', '-B', build, '-G', 'Ninja',
         '-DCMAKE_BUILD_TYPE=Release', '-DRAPIER_DIMENSION=2', '-DRAPIER_SHARED=OFF',
         '-DRAPIER_FEATURES=enhanced-determinism', '-DRAPIER_ENABLE_PARALLEL=OFF',
         '-DRAPIER_SIMD_LANES=4', '-DRAPIER_BUILD_TESTS=OFF', '-DRAPIER_BUILD_EXAMPLES=OFF'])
    # Invoke Cargo directly so a dependency change cannot silently rewrite the lock.
    run(['cargo', 'build', '--locked', '--manifest-path', source / 'Cargo.toml',
         '-p', 'rapier2d-ffi', '--release', '--features', 'enhanced-determinism',
         '--target-dir', build / 'cargo'])
    executable = build / ('fixture-sanitize' if args.sanitize else 'fixture')
    flags = ['-fsanitize=address,undefined', '-fno-omit-frame-pointer', '-g'] if args.sanitize else []
    run([os.environ.get('CXX', 'c++'), '-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror',
         '-DRAPIER_DIM2', '-DRAPIER_F32', '-DRAPIER_STATIC', *flags,
         '-I' + str(source / 'bindings/c/include'), FIXTURE / 'bridge.cpp', FIXTURE / 'fixture.cpp',
         build / 'cargo/release/librapier2d_ffi.a', '-ldl', '-lpthread', '-lm', '-o', executable])
    env = os.environ.copy()
    if args.sanitize:
        env['ASAN_OPTIONS'] = 'detect_leaks=1:halt_on_error=1'
        env['UBSAN_OPTIONS'] = 'halt_on_error=1'
    run([executable], env=env)


if __name__ == '__main__':
    main()

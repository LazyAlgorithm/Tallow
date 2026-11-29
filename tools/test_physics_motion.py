#!/usr/bin/env python3
"""Linux x64 D3b 3D motion-transition native gate; provider libraries are uninstrumented."""
import argparse
import os
from pathlib import Path
import platform
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def run(args, env=None):
    print('+', shlex.join(map(str, args)), flush=True)
    subprocess.run(list(map(str, args)), cwd=ROOT, env=env, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitize', action='store_true')
    parser.add_argument('--rapier-archive', type=Path, help='Explicit existing pinned Rapier3D archive; never modified')
    args = parser.parse_args()
    if platform.system() != 'Linux' or platform.machine() != 'x86_64':
        parser.error('This gate verifies Linux x64 only.')
    output = ROOT / 'build/physics-motion'
    output.mkdir(parents=True, exist_ok=True)
    flags = ['-std=c++20', '-O1', '-g', '-ffunction-sections', '-fdata-sections', '-Wall', '-Wextra', '-Werror']
    env = os.environ.copy()
    if args.sanitize:
        flags += ['-fsanitize=address,undefined', '-fno-omit-frame-pointer']
        env['ASAN_OPTIONS'] = 'detect_leaks=1:halt_on_error=1'
        env['UBSAN_OPTIONS'] = 'halt_on_error=1'
    cxx = 'clang++' if args.sanitize else 'c++'
    suffix = 'sanitize' if args.sanitize else 'test'
    binary = output / f'jolt-{suffix}'
    run([cxx, *flags, '-Ithird_party/joltc/include', 'native/tallow_physics.cpp', 'tests/physics-motion/jolt.cpp',
         'build/native/joltc/libjoltc.a', 'build/native/_deps/joltphysics-build/libJolt.a',
         '-Wl,--gc-sections', '-lpthread', '-o', binary])
    run([binary], env)
    stub = output / f'stub-{suffix}'
    stub_flags = ['-fsanitize=address,undefined', '-fno-omit-frame-pointer'] if args.sanitize else []
    run(['clang' if args.sanitize else 'cc', '-std=c11', '-Wall', '-Wextra', '-Werror', *stub_flags,
         '-Inative', 'native/tallow_rapier_stub.c', 'tests/physics-motion/stub.c', '-o', stub])
    run([stub], env)
    if args.rapier_archive:
        archive = args.rapier_archive.resolve(strict=True)
        binary = output / f'rapier-{suffix}'
        # The existing bridge has unused parameters in unrelated soft-body and
        # vehicle functions; retain all other warnings as errors.
        run([cxx, *flags, '-Wno-unused-parameter', '-Inative', '-Ithird_party/rapier/prebuilt/linux-x86_64/include',
             '-DRAPIER_STATIC', '-DRAPIER_DIM3', '-DRAPIER_F32', 'native/tallow_rapier.cpp',
             'tests/physics-motion/rapier.cpp', archive, '-Wl,--gc-sections', '-ldl', '-lpthread', '-lm', '-o', binary])
        run([binary], env)
    else:
        print('Rapier3D runtime SKIP: no explicit archive supplied.')


if __name__ == '__main__':
    main()

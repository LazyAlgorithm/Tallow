#!/usr/bin/env python3
"""Run planar native-provider conformance on the supported Linux x64 host.

Build the provider first with tools/build_rapier2d.py. This does not claim ECS,
managed, shared-pose, persistence or other-target conformance for D3b.
"""
import argparse
from pathlib import Path
import os
import platform
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def run(command, env=None):
    print('+', shlex.join(map(str, command)), flush=True)
    subprocess.run(list(map(str, command)), cwd=ROOT, env=env, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitize', action='store_true', help='Clang ASan/UBSan; Rust archive remains uninstrumented')
    parser.add_argument('--cxx', help='C++ compiler; defaults to clang++ with sanitizers, otherwise c++')
    args = parser.parse_args()
    if platform.system() != 'Linux' or platform.machine() not in ('x86_64', 'AMD64'):
        parser.error('This runner verifies Linux x64 only; other targets remain pending at D13a.')
    provider = ROOT / 'third_party/rapier2d/prebuilt/linux-x86_64'
    archive = provider / 'librapier2d_ffi.a'
    if not archive.exists():
        parser.error('Build the pinned provider first: python3 tools/build_rapier2d.py')
    output = ROOT / 'build/rapier2d'
    output.mkdir(parents=True, exist_ok=True)
    compiler = args.cxx or ('clang++' if args.sanitize else 'c++')
    flags = ['-std=c++20', '-O1', '-g', '-Wall', '-Wextra', '-Werror']
    environment = os.environ.copy()
    if args.sanitize:
        flags += ['-fsanitize=address,undefined', '-fno-omit-frame-pointer']
        environment['ASAN_OPTIONS'] = 'detect_leaks=1:halt_on_error=1'
        environment['UBSAN_OPTIONS'] = 'halt_on_error=1'
    for fixture in ('native', 'surface', 'filters', 'sensor', 'materials', 'combine-rules', 'gravity-scale', 'damping', 'continuous', 'rotation-lock', 'mass', 'sleep-policy', 'follower-contacts', 'point-forces', 'collider-frame', 'fixed-frames', 'ray-all', 'joint-status', 'colliderless', 'seams', 'stub'):
        binary = output / f'{fixture}-{"sanitize" if args.sanitize else "test"}'
        command = [compiler, *flags, '-Inative']
        if fixture != 'stub':
            command += ['-DTALLOW_RAPIER2D', '-DRAPIER_STATIC', '-DRAPIER_DIM2', '-DRAPIER_F32', f'-I{provider / "include"}']
        command += ['native/tallow_physics2d.cpp', f'tests/physics2d/{fixture}.cpp']
        if fixture != 'stub':
            command += [archive, '-ldl', '-lpthread', '-lm']
        command += ['-o', binary]
        run(command)
        run([binary], environment)


if __name__ == '__main__':
    main()

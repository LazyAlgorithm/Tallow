#!/usr/bin/env python3
"""Linux x64 Jolt ordered rigid pair stream gate. Provider archives are uninstrumented."""
import argparse
import os
from pathlib import Path
import platform
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitize', action='store_true')
    args = parser.parse_args()
    if platform.system() != 'Linux' or platform.machine() != 'x86_64':
        parser.error('This gate verifies Linux x64 only.')
    output = ROOT / 'build/physics-contact-stream'
    output.mkdir(parents=True, exist_ok=True)
    flags = ['-std=c++17', '-O1', '-g', '-fno-rtti', '-Wall', '-Wextra', '-Werror',
             '-DNDEBUG', '-DJPH_OBJECT_LAYER_BITS=32', '-DJPH_CROSS_PLATFORM_DETERMINISTIC',
             '-DJPH_OBJECT_STREAM', '-DJPH_USE_CPU_COMPUTE']
    env = os.environ.copy()
    if args.sanitize:
        flags += ['-fsanitize=address,undefined', '-fno-omit-frame-pointer']
        env['ASAN_OPTIONS'] = 'detect_leaks=1:halt_on_error=1'
        env['UBSAN_OPTIONS'] = 'halt_on_error=1'
    binary = output / ('sanitize' if args.sanitize else 'test')
    commands = [
        ['clang++' if args.sanitize else 'c++', *flags, '-Inative', '-Ithird_party/joltc/include',
         '-Ibuild/native/_deps/joltphysics-src', 'native/tallow_contact_probe.cpp',
         'tests/physics-contact-stream/native.cpp', 'build/native/joltc/libjoltc.a',
         'build/native/_deps/joltphysics-build/libJolt.a', '-lpthread', '-o', binary],
        [binary],
    ]
    for command in commands:
        print('+', shlex.join(map(str, command)), flush=True)
        subprocess.run(list(map(str, command)), cwd=ROOT, env=env, check=True)


if __name__ == '__main__':
    main()

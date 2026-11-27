#!/usr/bin/env python3
"""Linux host: real atomic replacement, failed writes/flush/rename, interrupted saves and concurrent readers."""
import argparse
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitize', action='store_true')
    args = parser.parse_args()
    output = ROOT / 'build/atomic-scene-save'
    output.mkdir(parents=True, exist_ok=True)
    binary = output / ('sanitize' if args.sanitize else 'test')
    flags = ['-std=c11', '-O1', '-g', '-Wall', '-Wextra', '-Werror', '-DTALLOW_ATOMIC_FILE_TESTING']
    env = os.environ.copy()
    if args.sanitize:
        flags += ['-fsanitize=address,undefined', '-fno-omit-frame-pointer']
        env.update(ASAN_OPTIONS='detect_leaks=1:halt_on_error=1', UBSAN_OPTIONS='halt_on_error=1')
    command = ['clang' if args.sanitize else 'cc', *flags, 'native/tallow_atomic_file.c',
               'tests/atomic-scene-save/native.c', '-o', str(binary)]
    print('+', shlex.join(command), flush=True)
    subprocess.run(command, cwd=ROOT, check=True)

    def run(path, phase=0, interrupt=0, success=1, exit_code=0):
        result = subprocess.run([binary, str(path), str(phase), str(interrupt), str(success)], env=env)
        assert result.returncode == exit_code, (path, phase, result.returncode)

    with tempfile.TemporaryDirectory(prefix='tallow-atomic-') as folder:
        root = Path(folder)
        path = root / 'document 雪.tscene'
        old, new = b'original scene\n', b'N' * 200000
        for phase in (1, 2, 3):
            path.write_bytes(old)
            run(path, phase, success=0)
            assert path.read_bytes() == old
            assert not list(root.glob('*.tallow-save-*'))
            run(path, phase, interrupt=1, success=0, exit_code=73)
            assert path.read_bytes() == old
            leftovers = list(root.glob('*.tallow-save-*'))
            assert len(leftovers) == 1
            for leftover in leftovers:
                leftover.unlink()
            # Interrupted creation must likewise leave no destination.
            path.unlink()
            run(path, phase, interrupt=1, success=0, exit_code=73)
            assert not path.exists()
            for leftover in root.glob('*.tallow-save-*'):
                leftover.unlink()
        run(path)
        assert path.read_bytes() == new
        path.chmod(0o640)
        run(path)
        assert path.stat().st_mode & 0o777 == 0o640
        assert path.read_bytes() == new
        run(root / 'missing/scene', success=0)
        directory = root / 'directory'
        directory.mkdir()
        run(directory, success=0)
        assert directory.is_dir() and not list(root.glob('*.tallow-save-*'))
        # A reader racing many replacements must always see a complete old or new file.
        path.write_bytes(old)
        errors = []
        done = threading.Event()
        def read():
            while not done.is_set():
                try:
                    if path.read_bytes() not in (old, new):
                        errors.append('partial document')
                except OSError as error:
                    errors.append(str(error))
        reader = threading.Thread(target=read)
        reader.start()
        try:
            writers = [subprocess.Popen([binary, str(path), '0', '0', '1'], env=env) for _ in range(12)]
            assert all(writer.wait() == 0 for writer in writers)
        finally:
            done.set()
            reader.join()
        assert not errors, errors
        assert path.read_bytes() == new and not list(root.glob('*.tallow-save-*'))
    print('D3b atomic-scene-save native RESULT PASS', flush=True)


if __name__ == '__main__':
    main()

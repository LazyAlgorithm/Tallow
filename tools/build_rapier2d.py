#!/usr/bin/env python3
"""Build the serial Rapier2D provider for a desktop platform: Linux x64, Windows x64 (also from Linux) or macOS.

Native desktop builds require the archive: tools/build.py runs this script automatically when it is missing (Rust is
needed only for that), and native/CMakeLists.txt fails rather than silently dropping the provider. Uses an isolated clone under ignored build storage;
--source is read-only.
"""
import argparse
from html.parser import HTMLParser
import os
from pathlib import Path
import platform
import shutil
import subprocess
from build_rapier import PLATFORMS, pinned, apply_bindings_changes, windows_cross_env

ROOT = Path(__file__).resolve().parents[1]


def run(command, env=None):
    print('+', subprocess.list2cmdline(list(map(str, command))), flush=True)
    subprocess.run(list(map(str, command)), check=True, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', default='https://github.com/dimforge/rapier',
                        help='read-only source to clone, never modified')
    host = {'Linux': 'linux', 'Windows': 'windows', 'Darwin': 'macos'}.get(platform.system())
    parser.add_argument('--platform', choices=sorted(PLATFORMS), default=host)
    args = parser.parse_args()
    if args.platform != host and (args.platform, host) != ('windows', 'linux'):
        parser.error(f'{args.platform} libraries are not built on this system.')
    if platform.machine() not in ('x86_64', 'AMD64') and host != 'macos':
        parser.error('Only x64 is built on Linux and Windows.')
    folder, library, target = PLATFORMS[args.platform]
    library = library.replace('rapier3d', 'rapier2d')
    env = os.environ.copy()
    if args.platform == 'macos':
        # The same oldest macOS as the engine's native libraries.
        env.setdefault('MACOSX_DEPLOYMENT_TARGET', '12.0')
    if target:
        run(['rustup', 'target', 'add', target])
        if host != 'windows':
            windows_cross_env(env)
    source = ROOT / 'build/rapier2d-source'
    build = ROOT / 'build/rapier2d'
    if not source.exists():
        run(['git', 'clone', '--no-hardlinks', '--no-checkout', args.source, source])
        run(['git', '-C', source, 'checkout', '--detach', pinned()])
    head = subprocess.check_output(['git', '-C', source, 'rev-parse', 'HEAD'], text=True).strip()
    if head != pinned():
        raise SystemExit(f'{source} is at {head}, expected {pinned()}; use a fresh cache.')
    apply_bindings_changes(source)
    # Planar-only changes: material cache invalidation and live sleep policy.
    # Keep this separate from the shared binding-only patches and the 3D build.
    for patch in sorted((ROOT / 'third_party/rapier2d/provider-changes').glob('*.patch')):
        if subprocess.run(['git', '-C', source, 'apply', '--reverse', '--check', patch],
                          capture_output=True).returncode:
            run(['git', '-C', source, 'apply', '--check', patch])
            run(['git', '-C', source, 'apply', patch])
        else:
            print(f'planar provider change already applied: {patch.name}')
    shutil.copyfile(ROOT / 'third_party/rapier2d/Cargo.lock', source / 'Cargo.lock')
    run(['cargo', 'build', '--locked', '--manifest-path', source / 'Cargo.toml',
         '-p', 'rapier2d-ffi', '--release', '--features', 'enhanced-determinism',
         '--target-dir', build / 'cargo'] + (['--target', target] if target else []), env=env)
    output = ROOT / 'third_party/rapier2d/prebuilt' / folder
    output.mkdir(parents=True, exist_ok=True)
    shutil.copy2(build / 'cargo' / (target or '') / 'release' / library, output / library)
    shutil.copytree(source / 'bindings/c/include', output / 'include', dirs_exist_ok=True)
    # Distribution notices follow the actual linked Rust toolchain, alongside the archive.
    sysroot = Path(subprocess.check_output(['rustc', '--print', 'sysroot'], text=True).strip())
    rust_notices = sysroot / 'share/doc/rust/COPYRIGHT-library.html'
    if not rust_notices.is_file():
        raise SystemExit('Missing Rust standard-library notices; install rust-docs before distributing this archive.')
    class NoticeText(HTMLParser):
        def __init__(self):
            super().__init__()
            self.parts = []
        def handle_data(self, data):
            self.parts.append(data)
    parsed = NoticeText()
    parsed.feed(rust_notices.read_text(encoding='utf-8'))
    notices = (ROOT / 'docs/2d-suite/evidence/d3/THIRD_PARTY_NOTICES.txt').read_text(encoding='utf-8')
    notices += '\n\nRust standard library (actual build toolchain):\n'
    notices += subprocess.check_output(['rustc', '--version', '--verbose'], text=True)
    notices += ''.join(parsed.parts)
    (output / 'NOTICES.txt').write_text('\n'.join(line.rstrip() for line in notices.splitlines()) + '\n',
                                        encoding='utf-8')
    print(f'Wrote {output}; reconfigure/rebuild native and relink Beef.')


if __name__ == '__main__':
    main()

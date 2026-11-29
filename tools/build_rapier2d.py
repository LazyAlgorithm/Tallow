#!/usr/bin/env python3
"""Build the selected serial Rapier2D provider for the verified Linux x64 host.

Native Linux x64 builds require the archive: tools/build.py runs this script automatically when it is missing (Rust
is needed only for that), and native/CMakeLists.txt fails rather than silently dropping the provider. Other targets
keep the stub until their build/conformance gates pass. Uses an isolated clone under ignored build storage;
--source is read-only.
"""
import argparse
from html.parser import HTMLParser
from pathlib import Path
import platform
import shutil
import subprocess
from build_rapier import pinned, apply_bindings_changes

ROOT = Path(__file__).resolve().parents[1]


def run(command):
    print('+', subprocess.list2cmdline(list(map(str, command))), flush=True)
    subprocess.run(list(map(str, command)), check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', default='https://github.com/dimforge/rapier',
                        help='read-only source to clone, never modified')
    args = parser.parse_args()
    if platform.system() != 'Linux' or platform.machine() not in ('x86_64', 'AMD64'):
        parser.error('Only Linux x64 has been verified; other targets keep the provider unlisted.')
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
         '--target-dir', build / 'cargo'])
    output = ROOT / 'third_party/rapier2d/prebuilt/linux-x86_64'
    output.mkdir(parents=True, exist_ok=True)
    shutil.copy2(build / 'cargo/release/librapier2d_ffi.a', output / 'librapier2d_ffi.a')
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
    parsed.feed(rust_notices.read_text())
    notices = (ROOT / 'docs/2d-suite/evidence/d3/THIRD_PARTY_NOTICES.txt').read_text()
    notices += '\n\nRust standard library (actual build toolchain):\n'
    notices += subprocess.check_output(['rustc', '--version', '--verbose'], text=True)
    notices += ''.join(parsed.parts)
    (output / 'NOTICES.txt').write_text('\n'.join(line.rstrip() for line in notices.splitlines()) + '\n')
    print(f'Wrote {output}; reconfigure/rebuild native and relink Beef.')


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Build Tallow from a source checkout on Linux or native Windows (Python 3.11+).

On Windows run from an x64 Visual Studio developer shell with clang-cl installed.
Cross-building Windows from Linux is handled by tools/windows/setup.sh instead.
"""
import argparse
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
sys.path.insert(0, str(__import__('pathlib').Path(__file__).resolve().parent))  # noqa: E402
import dotnet_sdk  # noqa: E402,F401  (the released .NET SDK Tallow pins, when installed)

NATIVE_TARGETS = ['tallow_native', 'bgfx', 'bimg', 'bimg_decode', 'bx', 'SDL3-static', 'joltc', 'Jolt', 'enet',
                  'shaderc', 'texturec', 'tallow_modelsettings', 'tallow_modelconv']


def ensure_rapier(root, parser, windows):
    """Build the pinned Rapier archives this checkout links when they are missing.

    Both physics backends are part of a native build, so a source build must not silently drop one. Rust (cargo)
    is needed only when an archive has to be made.
    """
    def have(path):
        # A stand-in or half-written archive is not a provider.
        return path.is_file() and path.stat().st_size > 100000

    if windows:
        archive = root / 'third_party/rapier/prebuilt/windows-x86_64/rapier3d_ffi.lib'
        missing = [] if have(archive) else [
            (archive, [sys.executable, root / 'tools/build_rapier.py', '--platform', 'windows'])]
        planar = root / 'third_party/rapier2d/prebuilt/windows-x86_64/rapier2d_ffi.lib'
        if not have(planar):
            missing.append((planar, [sys.executable, root / 'tools/build_rapier2d.py']))
    else:
        archive = root / 'third_party/rapier/prebuilt/linux-x86_64/librapier3d_ffi.a'
        missing = [] if have(archive) else [
            (archive, [sys.executable, root / 'tools/build_rapier.py', '--platform', 'linux'])]
        # On Linux tools/build_rapier2d.py builds x64 only.
        if platform.machine() in ('x86_64', 'AMD64', 'amd64'):
            planar = root / 'third_party/rapier2d/prebuilt/linux-x86_64/librapier2d_ffi.a'
            if not have(planar):
                missing.append((planar, [sys.executable, root / 'tools/build_rapier2d.py']))
    if not missing:
        return
    if not shutil.which('cargo'):
        parser.error('Physics provider archives are missing and cargo (Rust) is not installed:\n  '
                     + '\n  '.join(str(path) for path, _ in missing)
                     + '\nInstall Rust from https://rustup.rs and run this build again.')
    for path, command in missing:
        print(f'Rapier archive missing ({path}); building it now.', flush=True)
        subprocess.run([str(part) for part in command], cwd=root, check=True)


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', choices=['Debug', 'Release'], default='Debug')
    parser.add_argument('--jobs', type=int, default=min(os.cpu_count() or 1, 12))
    parser.add_argument('--skip-native', action='store_true', help='Reuse native dependencies built for this checkout.')
    parser.add_argument('--skip-shaders', action='store_true', help='Reuse the shipped/previously compiled engine shaders.')
    args = parser.parse_args()
    if sys.version_info < (3, 11):
        parser.error('Python 3.11 or later is required.')
    if args.jobs < 1:
        parser.error('--jobs must be positive.')
    if sys.platform not in ('linux', 'win32'):
        parser.error('This entry point supports Linux and Windows; see tallowengine.com/docs/macos for macOS.')
    windows = os.name == 'nt'
    beef = os.environ.get('BEEFBUILD', 'BeefBuild')
    # A native engine build regenerates the curated C# API exactly once.
    # Ordinary per-project C# builds do not invoke this script or BeefBuild.
    required = [beef, 'dotnet'] + ([] if args.skip_native else ['cmake', 'ninja', 'clang-cl' if windows else 'c++'])
    missing = [tool for tool in required if not shutil.which(tool)]
    if missing:
        parser.error('Missing build tools: ' + ', '.join(missing) + '. See tallowengine.com/docs/building-from-source.')

    def run(command):
        print('+', subprocess.list2cmdline(list(map(str, command))), flush=True)
        subprocess.run(list(map(str, command)), cwd=root, check=True)

    if not args.skip_native:
        ensure_rapier(root, parser, windows)
        run([sys.executable, root / 'tools/patch_textedit.py'])
        native = root / 'build' / ('native-win' if windows else 'native')
        configure = ['cmake', '-S', root / 'native', '-B', native, '-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release']
        if windows:
            configure += ['-DCMAKE_C_COMPILER=clang-cl', '-DCMAKE_CXX_COMPILER=clang-cl',
                          '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded', '-DCMAKE_POLICY_DEFAULT_CMP0091=NEW']
        run(configure)
        run(['cmake', '--build', native, '--target', *NATIVE_TARGETS, '-j', args.jobs])
    if not args.skip_shaders:
        run([sys.executable, root / 'tools/compile_shaders.py'])
    run([sys.executable, root / 'tools/make_licenses.py'])
    platform = 'Win64' if windows else 'Linux64'
    executable = root / f'build/{args.config}_{platform}/TallowLauncher' / ('TallowLauncher.exe' if windows else 'TallowLauncher')
    # Beef does not track native archive changes. Restore the last executable if the relink fails.
    previous = executable.with_name(executable.name + '.build-backup')
    if previous.exists():
        parser.error(f'Interrupted build backup exists: {previous}; restore it before retrying.')
    if executable.exists():
        executable.rename(previous)
    try:
        # Avoid stale native wrappers referring to removed/renamed engine API
        # members on the first pass. The first build emits the reflection
        # manifest; the second compiles the generated C ABI entrypoints.
        generated_beef = root / 'Engine/src/Scripting/CSharpBindings.Generated.bf'
        generated_beef.unlink(missing_ok=True)
        run([beef, f'-workspace={root}', f'-config={args.config}', f'-platform={platform}', '-verbosity=minimal'])
        if not executable.is_file():
            raise RuntimeError('Compiler did not produce the launcher.')
        manifest = root / 'build' / 'csharp-api-manifest.tsv'
        manifest.parent.mkdir(parents=True, exist_ok=True)
        run([executable, '--csharp-api-manifest', manifest])
        run(['dotnet', 'run', '--project', root / 'Managed/Tallow.BindingGen/Tallow.BindingGen.csproj',
             '--', '--manifest', manifest, '--engine-root', root])
        if not generated_beef.is_file():
            raise RuntimeError('Binding generator did not produce native wrappers.')
        run([beef, f'-workspace={root}', f'-config={args.config}', f'-platform={platform}', '-verbosity=minimal'])
        if not executable.is_file():
            raise RuntimeError('Second native build did not produce the launcher.')
        run(['dotnet', 'build', root / 'Managed/Tallow.ManagedRuntime/Tallow.ManagedRuntime.csproj',
             '--configuration', args.config, '--nologo'])
    except BaseException:
        if previous.exists():
            executable.unlink(missing_ok=True)
            previous.rename(executable)
        raise
    previous.unlink(missing_ok=True)
    run([sys.executable, root / 'tools/build_beef_language_service.py', '--platform', 'windows' if windows else 'linux'])
    print(f'Done. Launcher: {executable}')


if __name__ == '__main__':
    main()

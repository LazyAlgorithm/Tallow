#!/usr/bin/env python3
"""D3b manifest gate: real launcher/build/export refusals before project mutations.
Run after the full engine build; the pinned SDK is selected as other engine tools do.
"""
from pathlib import Path
import argparse
import json
import struct
import zlib
import subprocess
import tempfile

import dotnet_sdk  # noqa: F401
import engine_versions

ROOT = Path(__file__).resolve().parents[1]


def run(args):
    return subprocess.run([str(a) for a in args], cwd=ROOT, text=True, capture_output=True, timeout=120)


def snapshot(root):
    return {p.relative_to(root).as_posix(): p.read_bytes() if p.is_file() else None for p in root.rglob('*')}


def scramble(data, seed, salt):
    state = (seed ^ 0x7e55e2a5 ^ (salt * 2654435761)) & 0xffffffff or 0x7e55e2a5
    block = bytearray()
    for _ in range(4096):
        state ^= (state << 13) & 0xffffffff
        state ^= state >> 17
        state ^= (state << 5) & 0xffffffff
        block.append((state >> 11) & 255)
    return bytes(value ^ block[i % 4096] for i, value in enumerate(data))


def manifest_pack(path, manifest):
    # Native TPAK1 layout; a valid checksummed pack with only a manifest is enough
    # to prove rejection happens before assets/window/scene startup.
    data = manifest.encode('utf-8')
    crc = zlib.crc32(data)
    seed = 12345
    name = b'game.tallow'
    index = struct.pack('<H', len(name)) + name + struct.pack('<QIIIB', 32, len(data), len(data), crc, 0)
    header = b'TPAK1\0\0\0' + struct.pack('<IIQII', 1, 1, 32 + len(data), len(index), seed)
    path.write_bytes(header + scramble(data, seed, crc) + scramble(index, seed, 0xffffffff))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--player', type=Path, help='Also test a compiled standalone player against loose refusal manifests')
    options = parser.parse_args()
    launcher = ROOT / 'build/Debug_Linux64/TallowLauncher/TallowLauncher'
    build = ROOT / 'Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll'
    assert launcher.is_file() and build.is_file(), 'Build engine and Tallow.Build first'
    bad = ['', '-1', '+1', '1.0', '1e0', '"1"', '1 extra', '1 # comment', '4294967296', '1\0']
    texts = [f'minimumEngineDataVersion = {value}\n' for value in bad]
    texts += ['minimumEngineDataVersion\n', 'minimumEngineDataVersion 2\n',
              'minimumEngineDataVersion = 1\nminimumEngineDataVersion = 0\n',
              'minimumEngineDataVersion = 3\n', '\ufeffminimumEngineDataVersion = 4294967295\n',
              'name = Late\nminimumEngineDataVersion = 3\n']
    with tempfile.TemporaryDirectory(prefix='tallow-d3b-minimum-engine-') as folder:
        root = Path(folder)
        project = root / 'project'
        project.mkdir()
        (project / 'src').mkdir()
        (project / 'src/Sentinel.txt').write_text('retained')
        output = root / 'export'
        output.mkdir()
        (output / 'game.tallow').write_text('retained previous export')
        (output / 'sentinel').write_bytes(b'previous export bytes')
        engine = root / 'engine'
        engine.mkdir()
        (engine / engine_versions.MANIFEST).write_text(json.dumps(dict(engine='Tallow', version='test', build='0' * 40, project_format=1)))
        for i, text in enumerate(texts):
            manifest = text + 'name = Rejected\nengine = /missing/tallow\n'
            (project / 'project.tallow').write_text(manifest)
            before = snapshot(root)
            commands = [
                [launcher, '--game', '--project', project, '--headless', '--frames', '1'],
                [launcher, '--build-project', project, '--upgrade'],
                ['dotnet', build, '--project', project, '--engine-root', ROOT, '--generate-only'],
                ['dotnet', build, 'export', project, '--output', output, '--replace', '--engine-root', ROOT],
            ]
            if options.player:
                game = root / 'game'
                game.mkdir(exist_ok=True)
                (game / 'game.tallow').write_text(manifest)
                before = snapshot(root)
                commands.append([options.player.resolve(), '--game', game, '--headless', '--frames', '1'])
            for command in commands:
                result = run(command)
                assert result.returncode != 0, (i, command, result.stdout, result.stderr)
                assert 'minimumEngineDataVersion' in result.stdout + result.stderr, (i, command, result.stdout, result.stderr)
                assert snapshot(root) == before, (i, 'refusal modified files', command)
            for operation in (engine_versions.check_project_data,
                              lambda p: engine_versions.upgrade(p, engine),
                              lambda p: engine_versions.verify(p, engine),
                              lambda p: engine_versions.pin(p, engine / engine_versions.MANIFEST)):
                try:
                    operation(project)
                except ValueError as error:
                    assert 'minimumEngineDataVersion' in str(error)
                else:
                    raise AssertionError((i, 'Python tool accepted invalid/future data', operation))
                assert snapshot(root) == before
            print(f'case {i + 1}/{len(texts)}: launcher/build/export/Python' + ('/player' if options.player else '') + ' refusal preserves all files PASS')
        if options.player:
            packed = root / 'packed-game'
            packed.mkdir()
            for text in ['minimumEngineDataVersion = 3\n', 'minimumEngineDataVersion = 1\nminimumEngineDataVersion = 0\n']:
                manifest_pack(packed / 'game.tpak', text + 'name = PackedRefusal\n')
                before = snapshot(root)
                result = run([options.player.resolve(), '--game', packed, '--headless', '--frames', '1'])
                assert result.returncode != 0 and 'minimumEngineDataVersion' in result.stdout + result.stderr, (result.stdout, result.stderr)
                assert snapshot(root) == before
            print('Packed manifest future/duplicate refusal before game startup PASS')
        for text, minimum in [('', 0), ('minimumEngineDataVersion = 0', 0), ('minimumEngineDataVersion = 1', 1),
                              ('minimumEngineDataVersion = 2', 2),
                              ('\ufeffminimumEngineDataVersion\t=\t0001\r\n', 1),
                              ('# minimumEngineDataVersion = 3\nminimumEngineDataVersionNote = 3\n', 0)]:
            (project / 'project.tallow').write_text(text)
            assert engine_versions.check_project_data(project) == minimum
            result = run(['dotnet', build, '--project', project, '--engine-root', ROOT, '--generate-only'])
            assert result.returncode == 0, (text, result.stdout, result.stderr)
            assert (project / '.tallow-csharp/generated/Tallow.Game/Tallow.Game.csproj').is_file()
        print('D3b minimum-engine command refusal RESULT PASS')


if __name__ == '__main__':
    main()

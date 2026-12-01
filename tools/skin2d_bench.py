#!/usr/bin/env python3
"""D11a: compile the GPU skinning prototype shader to a temporary folder and compare it with the sprite pass.

Needs a display, a built launcher (./build.sh --config Release) and the locally built shaderc. Nothing is written into
the repository. The CPU-only timings by stage need none of this: TallowLauncher --skin2d-bench.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--config', default='Release', choices=['Debug', 'Release'])
    args = parser.parse_args()
    windows = os.name == 'nt'
    suffix = '.exe' if windows else ''
    native = root / 'build' / ('native-win' if windows else 'native') / 'bgfx/cmake/bgfx'
    compiler = os.environ.get('SHADERC', str(native / ('shaderc' + suffix)))
    platform = 'Win64' if windows else 'Linux64'
    launcher = root / 'build' / f'{args.config}_{platform}' / 'TallowLauncher' / ('TallowLauncher' + suffix)
    source = root / 'tests/skin2d-bench'
    with tempfile.TemporaryDirectory(prefix='tallow-skin2d-shader-') as folder:
        for backend, profile in [('spirv', 'spirv'), ('glsl', '430')]:
            output = Path(folder) / backend / 'vs_skin2d.bin'
            output.parent.mkdir()
            subprocess.run([compiler, '-f', str(source / 'vs_skin2d.sc'), '-o', str(output), '--type', 'vertex',
                            '--platform', 'windows' if windows else 'linux', '-p', profile,
                            '-i', str(root / 'third_party/bgfx.cmake/bgfx/src'), '-i', str(root / 'Engine/shaders/include'),
                            '--varyingdef', str(source / 'varying.def.sc'), '-O', '3'], check=True)
        result = subprocess.run([str(launcher), '--skin2d-bench', 'gpu', '--skin2d-shader', folder],
                                env=dict(os.environ, TALLOW_ROOT=str(root)))
    parser.exit(result.returncode)


if __name__ == '__main__':
    main()

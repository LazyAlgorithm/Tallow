#!/usr/bin/env python3
"""Compile the engine shaders using the locally built shaderc on Linux or Windows."""
import argparse
import os
from pathlib import Path
import subprocess


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--backend', action='append', choices=['spirv', 'glsl', 'essl', 'webgl', 'metal'],
                        help='Repeat to select backends; default is every shipped backend.')
    args = parser.parse_args()
    native = 'native-win' if os.name == 'nt' else 'native'
    compiler = os.environ.get('SHADERC', str(root / 'build' / native / 'bgfx/cmake/bgfx' / ('shaderc.exe' if os.name == 'nt' else 'shaderc')))
    source = root / 'Engine/shaders'
    targets = {'spirv': ('spirv', 'linux'), 'glsl': ('430', 'linux'), 'essl': ('310_es', 'android'),
               'webgl': ('300_es', 'asm.js'), 'metal': ('metal', 'osx')}
    failed = []
    # Shaders that are another shader's source with a define added after its first ($input) line: fs_cluster is fs_mesh
    # without lightmaps, which draws from buffers in the stages the lightmaps use (cluster LOD drawing); the _blend skies
    # draw the physical sky under a custom skybox (Skybox.bf); the _vfog pair read the volumetric fog's sums at each
    # fragment's own depth, for the see-through things and the water drawn after its apply (RenderViewVolumetric.bf).
    variants = {'fs_cluster': ('fs_mesh.sc', '#define TW_NO_LIGHTMAP 1\n'),
                'fs_cluster_vt': ('fs_mesh.sc', '#define TW_NO_LIGHTMAP 1\n#define TW_VT 1\n'),
                'fs_mesh_vfog': ('fs_mesh.sc', '#define TW_VFOG 1\n'),
                'fs_particle_lit': ('fs_particle.sc', '#define TW_LIT 1\n'),
                'fs_particle_vfog': ('fs_particle.sc', '#define TW_VFOG 1\n'),
                'fs_particle_lit_vfog': ('fs_particle.sc', '#define TW_LIT 1\n#define TW_VFOG 1\n'),
                'fs_terrain': ('fs_mesh.sc', '#define TW_TERRAIN 1\n'),
                'fs_water_vfog': ('fs_water.sc', '#define TW_VFOG 1\n'),
                'vs_cluster_debug': ('vs_cluster.sc', '#define TW_DEBUG 1\n'),
                'fs_cluster_debug_vt': ('fs_cluster_debug.sc', '#define TW_VT 1\n'),
                'fs_sky_custom_blend': ('fs_sky_custom.sc', '#define TW_SKY_BLEND 1\n'),
                'fs_env_sky_custom_blend': ('fs_env_sky_custom.sc', '#define TW_SKY_BLEND 1\n')}
    scratch = root / 'build' / 'shader-variants'
    scratch.mkdir(parents=True, exist_ok=True)
    for name, (original, define) in variants.items():
        lines = (source / original).read_text().split('\n', 1)
        (scratch / (name + '.sc')).write_text(lines[0] + '\n' + define + lines[1])
    for prefix, stage in [('vs_', 'vertex'), ('fs_', 'fragment'), ('cs_', 'compute')]:
        for shader in sorted(list(source.glob(prefix + '*.sc')) + list(scratch.glob(prefix + '*.sc'))):
            if shader.name == 'cs_template.sc':
                continue
            for backend in args.backend or list(targets):
                if backend == 'webgl' and (stage == 'compute' or shader.name.startswith(('vs_cluster', 'cs_clod', 'fs_cluster', 'fs_vt_feedback', 'fs_hzb_debug'))):
                    continue
                profile, platform = targets[backend]
                output = root / 'Engine/assets/shaders' / backend / (shader.stem + '.bin')
                output.parent.mkdir(parents=True, exist_ok=True)
                result = subprocess.run([compiler, '-f', str(shader), '-o', str(output), '--type', stage,
                                         '--platform', platform, '-p', profile, '-i', str(root / 'third_party/bgfx.cmake/bgfx/src'),
                                         '-i', str(source / 'include'), '-i', str(source), '--varyingdef', str(source / 'varying.def.sc'), '-O', '3'])
                if result.returncode:
                    failed.append(f'{shader.name} ({backend})')
    if failed:
        parser.exit(1, 'Shader compilation failed: ' + ', '.join(failed) + '\n')
    print('Engine shaders compiled successfully.')


if __name__ == '__main__':
    main()

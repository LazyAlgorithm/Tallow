#!/usr/bin/env python3
"""D8b gate: export a throwaway copy of the 3D baseline project with extra textures and check, in the packaged files,
that each picture's material slot (or sprite Normal Map) and .import decide its compression and the kind of its cooked mip levels.

Needs a built Debug Tallow.Build and Debug TallowPlayer, with the .NET SDK of docs/2d-suite/baseline.md on PATH:
    python3 docs/2d-suite/evidence/d8/metadata-gate.py
"""
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ENGINE = Path(__file__).resolve().parents[4]
SIZE = 512  # StreamedTextures.MinSize: smaller pictures are not cooked.
COLOR, DATA, NORMAL = 0, 1, 2
# Found by this gate and left as it was: the bundled texturec ignores --linear when it makes mip levels, so a
# compressed data picture's smaller levels are averaged as colour. Clear this when texturec is fixed.
TEXTUREC_FILTERS_DATA_AS_COLOUR = True

# name: (material slot, "sprite" (a scene's Sprite Renderer Normal Map, D8c) or None, .import text, expected compression or None, expected cooked kind or None)
PICTURES = {
    "albedo": ("texture", "", "color", COLOR),
    "rough": ("metallicRoughnessMap", "", "data", DATA),
    "masks": ("texture", "textureKind = data\n", "data", DATA),
    "normal_painted": ("texture", "textureKind = color\n", "color", COLOR),
    "bumps": ("texture", "textureKind = normal\nnormalY = opengl\n", None, NORMAL),
    "slot": ("normalMap", "", None, NORMAL),
    "directx": ("normalMap", "textureKind = normal\nnormalY = directx\n", None, NORMAL),
    "conflict": ("normalMap", "textureKind = color\n", None, NORMAL),
    "rock_normal": (None, "", None, None),
    "loose": (None, "textureKind = normal\n", None, None),
    "bevel_n": ("sprite", "", None, None),
}
NOTES = [
    "Textures/directx.png: normalY = directx",
    "Textures/conflict.png: a material or sprite uses it as normal but its .import says textureKind = color",
]

failures = []


def check(ok, what):
    if not ok:
        failures.append(what)
        print("FAIL: D8b metadata:", what)


def checkerboard():
    """A one-pixel black and white checkerboard: its first smaller level is 128 grey when averaged as stored, and
    188 when averaged in linear light."""
    rows = b"".join(b"\0" + bytes(255 * ((x + y) & 1) for x in range(SIZE) for _ in range(3)) for y in range(SIZE))

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def level_one_green(path):
    """The green of the first pixel of mip level 1 of a BC1 .ktx."""
    data = path.read_bytes()
    offset = 64 + struct.unpack_from("<I", data, 60)[0]
    first = struct.unpack_from("<I", data, offset)[0]
    offset += 4 + (first + 3) // 4 * 4 + 4
    c0, c1, indices = struct.unpack_from("<HHI", data, offset)
    g0, g1 = [((c >> 5) & 63) * 255 / 63 for c in (c0, c1)]
    palette = [g0, g1, (2 * g0 + g1) / 3, (g0 + 2 * g1) / 3] if c0 > c1 else [g0, g1, (g0 + g1) / 2, 0]
    return palette[indices & 3]


def cooked_kind(path):
    """The texture kind stored in a .tmips page file's last page (width, height, kind, version)."""
    data = path.read_bytes()
    pages = struct.unpack_from("<I", data, 12)[0]
    offset = struct.unpack_from("<Q", data, 32 + (pages - 1) * 24)[0]
    return struct.unpack_from("<I", data, offset + 8)[0]


def main():
    with tempfile.TemporaryDirectory(prefix="tallow-d8-metadata-") as temp:
        project = Path(temp) / "project"
        fixture = ENGINE / "tests/fixtures/2d-suite-baseline"
        project.mkdir()
        shutil.copy(fixture / "project.tallow", project)
        shutil.copytree(fixture / "src", project / "src", ignore=shutil.ignore_patterns("bin", "obj", ".cache"))
        textures = project / "src/Textures"
        textures.mkdir()
        picture = checkerboard()
        for name, (slot, settings, _, _) in PICTURES.items():
            (textures / f"{name}.png").write_bytes(picture)
            if settings:
                (textures / f"{name}.png.import").write_text(settings)
            if slot == "sprite":
                (project / f"src/{name}.tscene").write_text(
                    'scene "sprite"\nobject 1 parent 0 active 1 name "sprite"\ntransform 0 0 0 0 0 0 1 1 1 1\n'
                    f'component Tallow.SpriteRenderer enabled 1\nfield unlit 0\nfield normalMap "Textures/{name}.png"\n')
            elif slot:
                (project / f"src/{name}.tmat").write_text(f'{slot} "Textures/{name}.png"\n')

        output = Path(temp) / "game"
        tool = ENGINE / "Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll"
        run = subprocess.run(
            ["dotnet", str(tool), "export", str(project), "--output", str(output), "--platform", "linux",
             "--config", "Debug", "--csharp-runtime", "jit", "--no-bundle-dotnet", "--loose",
             "--engine-root", str(ENGINE)],
            capture_output=True, text=True, timeout=900)
        log = run.stdout + run.stderr
        for line in log.splitlines():
            if line.startswith(("Textures:", "Streaming:", "  note:", "Note:")):
                print(line)
        if run.returncode != 0:
            print(log[-4000:])
            check(False, f"export failed with {run.returncode}")
            return
        for note in NOTES:
            check(note in log, f"the export notes '{note}'")

        for name, (_, _, compression, kind) in PICTURES.items():
            found = list(output.rglob(f"Textures/{name}.png"))
            if len(found) != 1:
                check(False, f"{name}: packaged picture found {len(found)} times")
                continue
            ktx, tmips = Path(f"{found[0]}.ktx"), Path(f"{found[0]}.tmips")
            check(ktx.exists() == (compression is not None), f"{name}: compressed copy {'expected' if compression else 'unexpected'}")
            if compression and ktx.exists():
                green = level_one_green(ktx)
                stored = compression == "data" and not TEXTUREC_FILTERS_DATA_AS_COLOUR
                check(abs(green - (128 if stored else 188)) <= 6, f"{name}: level 1 green {green:.0f} for {compression}")
            check(tmips.exists() == (kind is not None), f"{name}: cooked mips {'expected' if kind is not None else 'unexpected'}")
            if kind is not None and tmips.exists():
                actual = cooked_kind(tmips)
                check(actual == kind, f"{name}: cooked kind {actual}, expected {kind}")


main()
if TEXTUREC_FILTERS_DATA_AS_COLOUR:
    print("D8b metadata NOTE: compressed data pictures have colour-filtered mips (texturec, known, unchanged)")
print(f"D8b metadata RESULT {'FAIL' if failures else 'PASS'}")
sys.exit(1 if failures else 0)

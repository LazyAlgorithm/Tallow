# D12c: mixed rendering, cameras and pixel captures

Linux x64, Debug, Vulkan on an NVIDIA GeForce RTX 3070 (driver 620.70.06), C#
JIT, windowed source run (not the editor, not an export). Base revision
2302ea3a.

## Reproduce

```sh
export PATH="$HOME/.dotnet:$PATH" DOTNET_ROOT="$HOME/.dotnet"
./build.sh --config Debug
python3 docs/2d-suite/evidence/d12/render-check.py "$PWD" /tmp/d12c-captures   # a new directory; needs a display
build/Debug_Linux64/TallowLauncher/TallowLauncher --render2d-test
```

The script copies `tests/fixtures/2d-suite-mixed` into the output directory,
builds its C#, and runs `Scenes/MixedRender.tscene` once per variant. A variant
is a text edit of that one scene. The tree is not modified.

## Result

[191 checks pass](render-results.txt) over 32 captures.
[Selected captures](render-captures.png) (name and capture width under each).
`--render2d-test` passes, including `D12c sprite-shader-diagnostic`.

The scene holds one actor with a SpriteRenderer, a MeshRenderer (unlit cube),
both bodies and a probe script, plus sprites and cubes for the overlap cases.
In every run the probe saw the actor and camera Transforms unchanged, so
snapping and composition changed render data only.

| Row | Evidence |
|---|---|
| orthographic, both mask | One camera draws both renderers of the actor |
| orthographic, sprites only | No cube or opaque mesh pixel; the actor sprite is whole |
| perspective, meshes only | No sprite colour and no sprite diagnostic |
| overlay | Perspective mesh camera plus a later depth-cleared sprite camera: sprites cover the mesh view, which is unchanged elsewhere |
| kept-depth composition | Orthographic mesh camera plus a later sprite camera with clear None equals the single both-mask picture (no pixel differs by more than 2) |
| separate cameras | Side-by-side viewports: no sprite in the mesh half, no opaque mesh in the sprite half |
| renderer enable | Disabling either renderer leaves the other visible on the same entity |
| opaque occlusion | The actor's cube hides its own farther sprite; the sprite covers a farther opaque cube |
| transparent policy | A sprite draws over a nearer transparent mesh, which still blends over an opaque one |
| ties | Layer beats order and depth, order beats depth, then nearer depth, then higher object ID |
| shader diagnostic | A mesh-shader material draws the magenta error quad and logs one warning |
| coverage and import | At 320x180 and 640x360 the 100x50 sprite covers 100x50 and 200x100 pixels, each from its own texel, for both pivots and both flips |
| filter override | The default filter blends texel edges at 2x; Point does not |
| shared source | A cube using the same picture is filtered smoothly while the sprite beside it stays nearest |
| subpixel pan and snap | 0.4 texel camera or snapped sprite offsets leave the picture identical; 0.6 moves one texel; Snap Off changes the picture |
| perspective snap | Snap On under a perspective camera logs one diagnostic and still draws |
| determinism | A repeated run is pixel-identical |

## Added here

- A sprite whose material names a custom shader (all custom shaders are mesh
  shaders) is drawn as a solid magenta quad and warned once per object. Before,
  the shader was silently ignored.
- `--window-size WIDTHxHEIGHT`: a launcher `--game` run ignores the project
  window size, so captures could not choose their resolution.

## Regressions

Headless, on the same build: `MixedRender`, `MixedAuto3D`, `MixedPlanarOwner`,
`MixedRuntime` (170 and 168 checks), `MixedLifetime` (267), the D1 3D scene and
the D5g playable pass. `--tilemap-test` and `--skeleton2d-test` pass.
`--physics2d-test` has no FAIL line before the known Debug teardown fault (exit
133).

## Limits

- Cameras have a renderer mask (Meshes, Sprites, Both) only. There is no
  object-layer culling mask, so two sprite cameras cannot show different sprites.
- Sprite materials cannot use custom shaders. A depth-test-off sprite overlay
  material and a sprite material tint are not implemented; the overlay shown is
  camera composition.
- Colours are read after tonemapping, so checks compare colour classes and the
  picture's own on-screen colours, not authored values.
- MSAA covers off-grid sprite edges partly: Snap Off changes the picture even
  below half a pixel.
- Editor Game view and Play, export, other GPUs and backends were not captured
  (D12e, D13a).

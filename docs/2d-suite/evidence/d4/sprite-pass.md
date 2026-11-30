# D4b: Sprite render pass

Scope: the sprite draw pass only. Camera render masks, pixel-perfect snapping, multiple 2D cameras, 3D composition and
exported-player verification remain D4c.

## Implemented

- `Engine/src/Render/SpriteRenderPass.bf` (`SpritePass`, `SpriteDraw`, `SpriteVertex`):
  - Gathered every active `SpriteRenderer` in a camera's frustum, honouring the view's hidden objects, `onlyObject`,
    editor-only objects and destroyed/inactive objects. Invalid settings are skipped, not clamped.
  - Sort through `SpriteSortKey.Compare` (ascending layer, order, far-to-near camera depth, scene ID, slot).
  - Atlas UVs from `region`/`sourceSize`: image bottom is texture v 1, flips swap the region edges, a zero region
    draws the whole picture.
  - Six vertices per sprite with world position, tint (`0xAABBGGRR`) and atlas UV; adjacent draws sharing texture,
    alpha mode, cutout and sampler are one batch; sorted order is never changed.
  - One dynamic vertex buffer per view (grown on demand, released by `Gfx.Shutdown`), drawn per batch with
    `set_dynamic_vertex_buffer`.
  - Straight and Cutout blend with SrcAlpha/OneMinusSrcAlpha RGB and One/OneMinusSrcAlpha alpha, depth test against
    the opaque scene and no depth write; Opaque writes depth. Cutout discards below `cutoff`. Depth testing is off
    only for a future overlay material; no cull so reversed or mirrored quads still draw.
- `Engine/shaders/vs_sprite.sc`, `fs_sprite.sc`: unlit quad, tint times texture, colour decoded to linear light as
  `fs_mesh`'s unlit path does. Compiled for spirv, glsl, essl, webgl and metal.
- `RenderView`: one new bgfx view (`SpriteView = 16`, after transparency 13/underwater 14-15 and before the viewmodel,
  which moves to 17). `ViewCount` 28 -> 29; later passes shift by one and every view base derives from it.
- `SpriteRendererData`: `cutoff` (default 0.5, `Range(0,1)`) and `SpriteFilter` (`Inherit`/`Point`). Point is a
  draw-local sampler override (`Gfx.SamplerPointClamp`), so a shared texture a mesh uses is never mutated.
  `InvalidCutoff` validation. C# bindings and the component catalog regenerated.
- `Assets`/`Textures`: picture source size recorded at load (also for compressed copies), so atlas regions map to
  texture coordinates; exposed as `Assets.TextureSize`.
- ARCHITECTURE.md: 29-view camera range and the sprite pass in the camera render order.

## Verification

```
BeefBuild -workspace=... -config=Debug -platform=Linux64   # PASS (warnings only, pre-existing)
python3 tools/compile_shaders.py                           # all backends, vs_sprite/fs_sprite made
TallowLauncher --render2d-test                             # D4 sprite-authoring PASS, D4b sprite-pass PASS
python3 tools/gen_csharp_components.py build/component-catalog.tsv --check   # matches
dotnet build Managed/Tallow.API/Tallow.API.csproj           # PASS
dotnet build Managed/Tallow.ManagedRuntime/...               # PASS
TALLOW_ROOT=<worktree> TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800, D3b5 managed-authoring PASS, exit 0
TALLOW_ROOT=<worktree> TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --physics2d-test
    # D3a-D3c all RESULT PASS (runner exits 133 from the pre-existing Debug teardown trap)
```

Windowed smoke (not committed): a copy of the baseline fixture with a `SpriteRenderer` (Cutout, Point filtering,
empty texture) ran 60 frames on Vulkan, 1600x900, exit 0, no bgfx validation errors.

## Limits and remaining

- Sprite material and lit sprites are not used by the pass yet: a `material` is ignored (D8 owns lit sprites).
- Pixel snapping, camera render mask, multiple 2D cameras, 3D composition and exported-player verification are D4c.
- Sprites are not in the depth/velocity pass, so motion blur and temporal upscaling see no sprite motion.
- Atlas padding/extrusion and mip-safe regions remain D9; a sprite with a streamed or virtual texture falls back to
  whole-image UVs because `Assets.TextureSize` does not know its size.

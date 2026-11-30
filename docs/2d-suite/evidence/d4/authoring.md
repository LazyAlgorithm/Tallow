# D4a: Sprite Renderer authoring data

Scope: the `SpriteRenderer` ECS component only. The sprite draw pass (D4b) and camera/composition
plus exported-player verification (D4c) remain open; D4 was split in the progress plan.

## Implemented

- `Engine/src/Render/SpriteRenderer.bf`:
  - `SpriteRendererData` (`[Component, HandleData]`): texture path, atlas region (`region.xy` bottom-left
    texel, `region.zw` size), untrimmed `sourceSize`, tint, material, `flipX`/`flipY`, normalized
    bottom-left `pivot`, explicit `size` per axis, `pixelsPerUnit` (default 100), `sortingLayer`,
    `sortingOrder`, `SpriteSnapMode` (`Inherit`/`Off`/`On`), `SpriteAlphaMode` (`Straight`/`Opaque`/
    `Cutout`) and `unlit`.
  - `SpriteRendererError` validation: schema, region, pivot, size, pixels-per-unit and tint. Invalid
    values are kept for repair, never clamped.
  - `SpriteRenderer` handle helpers: `SourceSize`, `NaturalSize`, `WorldSize`, `PivotOffset`,
    `WorldBounds`, and a `DrawGizmos` quad so the Scene view shows the sprite plane.
  - `SpriteSortKey.Compare`: ascending layer, ascending order, far-to-near camera depth, scene object
    ID, then renderer slot.
- `Engine/src/Render/SpriteRendererTest.bf`, run from `--render2d-test`: defaults, all fields through
  a canonical scene round trip, disabled state, no-proxy entity identity, every validation failure,
  natural/explicit/pivot/flip/bounds geometry, and overlapping-sprite stable ordering.
- C# bindings regenerated (`Managed/Tallow.API/NativeComponents.Generated.cs`) and a hand-written
  `Transform` partial added. The component catalog now skips `[Component]` fixtures nested in a test
  class, so the D3c `Probe2D` fixture is not exposed as a game component.

## Commands and results

```
BeefBuild -workspace=... -config=Debug -platform=Linux64   # PASS (warnings only, pre-existing)
TallowLauncher --render2d-test                             # D4 sprite-authoring RESULT PASS
TallowLauncher --write-component-catalog build/component-catalog.tsv
python3 tools/gen_csharp_components.py build/component-catalog.tsv [--check]  # matches
dotnet build Managed/Tallow.API/Tallow.API.csproj          # PASS
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800, D3b5 managed-authoring PASS, exit 0
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --physics2d-test
    # all D3a-D3c RESULT PASS (runner exits 133 from the pre-existing Debug teardown trap)
```

## Remaining

- D4b: sprite draw pass (dedicated view, batching, atlas UVs, ordering, culling, alpha modes,
  filtering, GPU lifetime).
- D4c: camera render mask, pixel-perfect/snap, multiple 2D cameras and 3D composition, exported
  player verification with a plain texture.

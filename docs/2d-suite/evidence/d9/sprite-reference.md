# D9.3: runtime sprite references

Sources: `Engine/src/Sprites/SpriteReference.bf` (`SpriteAssets`, `SpritePieces`), `Engine/src/Render/SpriteRenderer.bf`
and `SpriteRenderPass.bf`, gate `SpriteReferenceTest.bf`. Formats: `sprite-sheet.md`, `sprite-atlas.md`.

## Component fields

Added to `SpriteRenderer` (schema stays 1; older scenes and prefabs load with the defaults and draw as before). The
managed component is generated from the same fields.

| Field | Default | Meaning |
| --- | --- | --- |
| `sheet` | empty | `.tsprites` path, relative to the project. Empty: the plain texture sprite. |
| `regionId` | 0 | Stable region ID. 0: look up by `regionName`. Negative is `InvalidRegion`. |
| `regionName` | empty | Name when chosen, for lookup at ID 0 and for diagnostics. |
| `atlas` | empty | `.tatlas` path to draw from. |
| `drawMode` | `Simple` | `Simple` or `Sliced` (other values: `InvalidDrawMode`). |

With a `sheet`, picture, rectangle, pivot, border and pixels per unit come from the region; `texture`, `region`,
`sourceSize`, `pivot` and `pixelsPerUnit` are not used. `size`, flips, color, sorting, alpha, sampling, snapping and
lighting work as before. Bounds, picking and natural size follow the resolved region.

Beef helpers: `SetSprite(sheetPath, name)` stores path, ID and name; `ReferenceStatus(message)` returns the
`SpriteRefStatus` and its text. C# reads and writes the fields; it has no separate status query.

## Resolution and diagnostics

`SpriteSheet.Resolve` decides the status:

- `Ok`, `Renamed`: the region draws (`Renamed` warns).
- `Remapped`: a removed ID with a replacement draws the replacement and warns.
- `Removed`, `Unknown`: nothing draws, nothing is picked, bounds are invalid, and a warning is logged.

A missing or damaged sheet is `Unknown` with the load error. A region that no longer fits its picture or border does not
draw. Each distinct warning (`<sheet>: <text>`) is logged once until the cache is dropped.

## Drawing

- Nine-slice cuts the region at its border; corners keep `border / pixelsPerUnit` metres, edges and middle stretch. A
  quad smaller than two opposite borders squeezes them in proportion and has no middle on that axis.
- Flips mirror the picture inside the quad; quad and pivot stay.
- A sprite is one or more rectangles in the existing sorted vertex stream. Batching rules and sorted order are
  unchanged.
- With an `atlas`, the cooked entry (keyed by sheet path relative to the atlas folder, and region ID) supplies page UVs,
  including rotation and trim. Pages are uploaded on first use, with mips only when the atlas has `mips` above 0, and
  their CPU pixels are then freed.
- The sheet picture is used instead, with a warning, when the atlas is not cooked, lacks the region, or is older than it
  (size or pixel hash differs).
- A lit sprite with a normal map always uses the sheet picture, because the normal map shares its layout.

Sheets and atlases are cached, failures included. Saving either in this process, `Assets.Forget` and `Assets.Clear`
drop the cache and the page textures. Files changed by another process are not watched.

## Export and packing

The export cooks every `.tatlas` in its staging copy with the host player (`--cook-sprite-atlases <staging>`, handled in
`GameMain.Run` and `Application`) before texture compression. Any atlas that cannot be cooked fails the export. `.tsprites`
and `.tatlas` are scanned for the paths they name; `.tatlasc` is stored uncompressed in the pack. The sheet pictures ship
as ordinary textures. Page textures are not block compressed.

## Verification (2026-11-30, Linux x64 Debug)

- `BeefBuild` of the engine workspace and `Player`: passed. `Tallow.Build` and `Tallow.ManagedRuntime`: 0 errors.
  `NativeComponents.Generated.cs` regenerated; the generator `--check` passes.
- `--sprite-reference-test`: `D9.3 sprite-reference 113 checks RESULT PASS` (texel-exact CPU sampling from the sheet
  picture and from rotated and trimmed pages; nine-slice including squeezed; flips; batching; fallbacks; diagnostics;
  scene and prefab round trip and an older scene; packed read; the cooking step).
- `--sprite-atlas-test` 121 and `--sprite-asset-test` 95 PASS; `--render2d-test` and `--image2d-test` PASS; D1
  `--frames 9000` PASS (y=0.4800).
- Linux export (C# JIT) of a temporary project with one sheet and atlas: `1 of 1 atlases cooked`; the exported game ran
  headless and windowed (Vulkan). With picture compression off, a captured frame of the same sliced, upright, flipped and
  wide sprites drawn from the sheet picture and from the atlas differed by at most 6/255 per channel, comparing pixels
  at least 8 px inside each sprite.

## Observed and not covered

- `textureFilter Point` showed linear filtering in the windowed Vulkan capture, for plain texture sprites as well as
  sheet sprites. The sampler code is the same as before D9.3; the cause was not investigated.
- With linear filtering, a sprite drawn from the sheet picture blends with neighbouring texels at its edges; atlas
  extrusion avoids that.
- Not covered: editor Inspector tools for choosing regions and command-line cooking (D9.5), tiles (D9.4), playing sheet
  animations, Windows and other export targets, a managed status query.

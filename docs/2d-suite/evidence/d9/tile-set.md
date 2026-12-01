# D9.4: tile set assets

Sources: `Engine/src/Sprites/TileSet.bf`, `TileSetAssets.bf` (`TileAssets`), gate `TileSetTest.bf`. Sheet format and
region resolution: `sprite-sheet.md`.

## Model

A `.ttileset` file holds the cell size in metres (default 1×1, positive, at most 10000) and tiles:

- a `uint32` ID and a unique name (name rules as sheet regions);
- a sprite region: `.tsprites` path relative to the tile set's folder (no `..`, absolute or drive paths), stable region
  ID, the region's name and pixel hash at the last import;
- draw mode `Cell` (the region fills the cell; pivot and pixels per unit unused) or `Sprite` (natural size, region
  pivot at the cell's centre);
- collision (below).

Tile IDs are per tile set, start at 1 and are never reused; 0 is an empty cell. Removed tiles are retired records with
an optional redirect ID. At most 16384 live tiles and 65536 live plus retired records. One tile set may use several
sheets.

## Collision

| Field | Default | Rule |
| --- | --- | --- |
| mode | `None` | `None`, `Full` (the whole cell) or `Shapes` |
| shapes | none | `Shapes` only, 1..16 |
| trigger, membership, mask | off, 1, all | as `Collider2D` |
| friction, bounciness | 0.5, 0 | finite, friction ≥ 0, bounciness 0..1 |

A shape is a `Polygon` (3..64 points, convex, every point a hull corner) or an open `EdgeChain` (2..64 points, no
repeated neighbours). Points are in cell coordinates: (0,0) bottom-left, (1,1) top-right, none outside.
`TileShape.Points(cellSize)` gives metres about the cell centre, the form `Collider2DData.points` takes. Combine modes
are not stored. Merging adjacent tiles' outlines is D9a's work.

## File format 1.0 and 1.1

Line-based text: `ttileset 1 0`, `cell`, `next`, then `tile` and `retired` lines, each followed by exactly the number of
`shape` lines it declares, then `end`. 1.1 (D9b auto-tiling, `tilemap-editor.md`) adds, after those, `terrain "name"
edges|blob N` lines, each followed by N `rule <mask> <tileId>` lines in ascending mask order. A set without terrains is
still written as 1.0, and readers from before D9b refuse 1.1. Other versions, unknown lines, invalid collision,
redirects to missing IDs and a missing `end` are refused; a failed parse changes nothing. Saving is atomic, refuses
text that would not load, and is deterministic (ID order, round-trip floats). Loading goes through `AssetPack` (loose or packed). The export scans
`.ttileset` for the sheets it names.

## Import and diagnostics

- `Refresh(sheetPath, sheet, report)` updates the tiles of one sheet: a renamed region updates the saved name, a
  redirected region is taken over, changed pixels are reported once (mentioning shapes when the tile has them), and a
  removed or unknown region is reported and left unchanged. Tile IDs, names and collision never change.
- `Import(sheetPath, sheet, report, error)` refreshes, then adds a tile for each live region no tile (retired included)
  has used, in region ID order, named after the region with `_2`, `_3` … when taken. It changes nothing if they do not
  fit.
- `RefreshAll(assetPath, report)` refreshes every referenced sheet; `Diagnose(assetPath, messages)` reports the same
  problems without changing anything. An unreadable sheet is one message.
- Neither saves. A missing region is resolved by re-pointing the tile (`SetRegion`), remapping the region in the sheet,
  or removing the tile and remapping its ID (`Remap`).

## Contract for the tilemap runtime (D9a)

- Store tile set path (relative to the project), tile ID and, for diagnostics, the tile name. Never store region IDs.
- `TileAssets.Resolve(path, id, savedName, out tile, out source, message)` returns the tile's `SpriteRefStatus` (`Ok`,
  `Renamed`, `Remapped`, `Removed`, `Unknown`). ID 0 resolves to no tile with `Ok`.
- Collision applies whenever `tile` is not null, even when its picture is missing (`source.valid` false).
- `TileAssets.Quad` places the picture relative to the cell centre.
- `tile` is borrowed; `SpriteAssets.Invalidate` (a save of a tile set, sheet or atlas in this process, `Assets.Forget`,
  `Assets.Clear`) frees it. Files changed by another process are not watched. Each distinct warning is logged once.
- Atlas drawing uses the existing `SpriteAssets.AtlasEntry` with the tile's sheet path and region ID.

## Verification (2026-11-30, Linux x64 Debug)

- `BeefBuild` of the engine workspace and `Player`: passed. `Tallow.Build`: 0 warnings, 0 errors.
- `--tileset-test`: `D9.4 tileset 133 checks RESULT PASS` (model, IDs and redirects; collision validation and metre
  conversion; format round trip and refusals; import and refresh across a repacked, renamed, removed and edited sheet;
  loose and mounted-pack loading and resolution).
- `--sprite-asset-test` 95, `--sprite-atlas-test` 121, `--sprite-reference-test` 113, `--render2d-test` and
  `--image2d-test` PASS; D1 `--frames 9000` PASS (y=0.4800).

The launcher adds an `engine =` line to the fixture's `project.tallow` when run; it was reverted.

Not covered here: tilemaps, drawing, physics and exports (`tilemap-runtime.md`), palettes, auto-tiling and tile
editing (`tilemap-editor.md`). Not covered anywhere yet: a managed API, Windows and other targets.

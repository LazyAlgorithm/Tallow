# D9a: tilemap runtime

Sources: `Engine/src/Sprites/TileGrid.bf` (asset), `Tilemap.bf` (component, caches, collision), `TilemapTest.bf`;
drawing in `Engine/src/Render/SpriteRenderPass.bf`. Tile contract: `tile-set.md`.

## `.ttilemap` 1.0

```
ttilemap 1 0
cell 1 1
tile 1 "Tiles/ground.ttileset" 1 "ground_0"      # palette: reference, tile set, stable tile ID, name when added
layer "Default" sort 0 0 visible 1 collision 1 color 1 1 1 1
run -20 -5 25 1                                  # x y length reference
end
```

(Comments are not part of the format.) Cell coordinates are signed, within ±1000000; cell (x, y) covers
x..x+1, y..y+1 cells from the object's origin. Empty cells are not stored. Layers keep file order, each with a sorting
layer and order, visibility, a collision switch and a tint. Cells hold a palette reference to a tile set's stable tile
ID, so renaming or reordering tiles does not change a map. Runs are written by ascending y then x and must not overlap.
Limits: 32 layers, 4096 palette entries, 2^20 cells, cell size up to 1000. Other versions and unknown or invalid lines
are refused; a failed parse changes nothing. Loading is loose or packed.

## Component and runtime

`Tilemap` fields: `map`, `atlas`, `color`, `sortingLayer`, `sortingOrder`, `collision`, `textureFilter` (in scene
text, the number: `1` is Point). The handle has `GetTile`, `SetTile`, `ClearTile`, `WorldToCell` and `CellToWorld`.
Edits change a per-object working copy: they are not written to the file or the scene and end with Stop or Clear.

- Cells are grouped in 16×16 chunks (floor division, so negative cells work). Each chunk caches its quads and its
  collision spans; an edit marks only its chunk. Reloaded sprite assets reset the caches and keep edited cells.
- Drawing: each chunk's bounds are tested against the view frustum; chunks in view join the sprite pass's sorted draws.
- Collision: full-width boxes (full tiles, slabs) of equal material are joined along rows across chunk edges and layers,
  and rows of equal width are stacked, so a floor has no seam at a chunk boundary. Other polygons and chains are one
  body per cell.
- Bodies are static 2D bodies bound to the tilemap's object (`PhysicsBodies2D.BindAuxiliary`), so contacts and queries
  report it. Synchronization before a planar step diffs colliders by value: unchanged ones keep their bodies. Moving
  the object remakes them.

## Seams

Sheet regions that touch in a picture bleed into each other at tile edges: with linear filtering, and also with point
filtering under multisampling (the default, 4x), where a pixel shared by two tiles is shaded at a texture coordinate
just outside the region. Seen in the exported fixture at a fractional camera scale: lines of the neighbouring region
(and sky, where it is clear) along some tile edges; none with antialiasing off. Set `atlas` to a `.tatlas` with
`extrude` 1 or more (the fixture does), which removes them with the default antialiasing. `SpriteRenderer` sheet regions
share this property; it was not changed.

## Verification (2026-11-30, Linux x64 Debug)

- BeefBuild (engine, Player) and Tallow.Build: passed. `tools/gen_csharp_components.py --check`: matches.
- `--tilemap-test` (fixture `2d-suite-baseline`): `D9a tilemap 75 checks RESULT PASS`: format round trip and
  refusals, negative cells, chunk culling counts, rebuild counts after edits, seamless floor bodies across chunk edges,
  holes, slab, slope and trigger collision, a sliding box, cut and fill edits, switching, moving, destroy, Stop, Clear.
- Export of `tests/fixtures/2d-suite-tilemap`, then the exported player with `--headless --frames 40000`:
  `D9a RESULT PASS boxes=True falls=True slides=True contact=1:Level corner=0.000,1.400 negative=-2.600 edge=-2.600
  decor=-2.600 ledge=0.900 hole=-488.1 slider=15.122 height=0.4000..0.4000 gain=0.951..1.045 bits=41714A90`
  (identical in a rendered run).
- Pixels: two `--frames 900 --screenshot` runs of that export, and one of a copy with `orthographicSize 11.3`:
  `python3 docs/2d-suite/evidence/d9/tilemap-check.py a.png b.png fractional.png` PASS (identical runs; floor, column
  and block solid across chunk edges x = -16, 0 and y = 0; hole, empty cells and the slab's clear half show sky).
- `--tileset-test` 133, `--sprite-reference-test` 113, `--sprite-atlas-test` 121, `--sprite-asset-test` 95,
  `--sprite-editor-test` 110, `--render2d-test`, `--image2d-test` and D1 `--frames 9000` (y=0.4800): PASS.
  `--physics2d-test`: 102 `RESULT PASS`, no `FAIL`, then the pre-existing Debug teardown exit 133.

Not covered: managed C# tile editing and queries (only the component fields are bound); editor painting, picking,
bounds and previews (added by D9b, `tilemap-editor.md`); 2D lighting (tiles are unlit); per-cell polygons are not
merged, and stacked boxes of differing widths meet at internal edges (walls beside wider floors); one contact pair per body, so editing under a
resting body can repeat enter and exit; in edit mode a removed tilemap's caches stay until Play or Clear; Windows.

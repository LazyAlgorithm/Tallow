# D9b: the Tilemap Editor

Sources: `Engine/src/Sprites/TilemapEditor.bf` (`TilemapEditorSession`, no UI), `TilemapEditorScript.bf` (script
commands), `TileTerrain.bf` (auto-tiling rules), gate `TilemapEditorTest.bf`; window
`Editor/src/Tools/TilemapEditorWindow.bf`. Formats: `tile-set.md`, `tilemap-runtime.md`, `sprite-sheet.md`.

## Opening

Window > Tilemap Editor; double-click a `.ttilemap` or `.ttileset` in the Project panel. A new map has one layer,
`Ground`. Opening a map reads the tile sets its cells use; the palette combo switches between the open ones, and
"New..." / "Open..." add others. "Import Sheet..." adds a tile for every unused region of a `.tsprites` inside the tile
set's folder.

## Painting

| Tool | Left drag | Right drag |
| --- | --- | --- |
| Paint (B) | paint the brush | erase |
| Erase (E) | erase | erase |
| Rectangle (R) | drag out, release to paint | drag out, release to erase |
| Fill (F) | fill the region on press | empty the region |
| Pick (I) | make the tile under the pointer the brush | same |

- The brush is a palette tile or a terrain. Fill covers the 4-connected region of the same terrain, else of the same
  tile; empty space is filled only inside the box around the layer's cells.
- A drag is one undo step; fast drags paint every cell on the line; Esc cancels the drag.
- Wheel zooms, middle drag or Space + drag pans, Ctrl+0 fits. G toggles the grid, C the collision overlay. The status
  line shows the layer, undo position, pointer cell and last message.

## Layers

Add, remove (one always remains), rename, reorder, show or hide, sorting layer and order, tint and collision switch, as
stored in `.ttilemap`. Painting changes only the selected layer. The map's cell size and the tile set's cell size are
edited separately.

## Collision metadata

Picking a palette tile shows its name, draw mode and collision: none, full cell or shapes, with presets (halves,
slopes), outlines clicked on the tile picture (snapped to sixteenths; polygon or edge chain), per-point dragging,
trigger, layers, mask, friction and bounciness. Invalid collision is refused (rules in `tile-set.md`). These belong to
the tile set, so every map using the tile follows.

## Auto-tiling

A tile set holds named terrains, `edges` (16 neighbour patterns) or `blob` (47; a corner counts only when both adjacent
edges do). Mask bits: N=1, NE=2, E=4, SE=8, S=16, SW=32, W=64, NW=128. In the Auto-tiling panel, click a pattern to give
it the picked tile and right-click to clear it. A tile belongs to at most one terrain; a set holds at most 64.

A terrain brush chooses each painted cell's tile from its neighbours in the same terrain on that layer, and retiles
the neighbours (also after erasing). A pattern with no rule takes the rule with the fewest differing edges, then
corners, then the lower mask. Cells painted with a plain tile brush keep that tile during the stroke. Changing rules
does not retile painted cells by itself: paint them again, or use the `autotile` script command on a rectangle.

## Scene and prefab references

"Place in Scene" (saved maps) or dragging a `.ttilemap` into the Scene view makes an object with a `Tilemap` component;
a dropped one is snapped to a whole cell on z = 0. Scenes and prefabs store the project-relative map path, so a saved
edit reaches every placed copy. The Scene view picks filled cells and frames them.

## References and changed source pictures

- Maps refer to tiles by tile set path and stable tile ID. "Replace in map" moves cells to another tile of the set
  (`replace` also works across sets). "Removed Tiles" restores a tile or gives it a replacement; "Refresh References"
  then updates the map's names and moves remapped cells. Unresolved cells are kept and reported.
- "Update Sources" reads changed pictures into their sheets keeping region IDs (`sprite-sheet.md`), refreshes the open
  tile sets and the map's references, and keeps tile IDs, cells, collision and rules. "+ New Tiles" also adds tiles for
  new regions. Nothing is written until Save.
- "Check" lists unreadable assets, tile and terrain problems, pictures changed since import and cells that do not
  resolve, and changes nothing.
- Atlases are not re-packed. A stale one is not used: drawing falls back to the sheet picture with a warning
  (`sprite-reference.md`).

## Saving and undo

- Save (Ctrl+S) writes reimported sheets, then changed tile sets, then the map. If any of them changed on disk since it
  was read, nothing is written. It also refuses while a reimported sheet has unsaved changes in the Sprite Editor.
- Each command is one undo step (128 steps, 64 MiB of snapshots; Ctrl+Z / Ctrl+Y while the window has focus). Undo
  never frees a tile ID that reached disk. A tile set without unsaved changes is read again after an asset reload (such
  as a save elsewhere in the editor) if its file differs, and its undo steps are dropped. Other programs' changes are
  not watched; Save refuses to overwrite them.
- Opening, creating or closing a map, or closing the window, over unsaved changes asks Save / Discard / Cancel.

## Headless commands

`TallowLauncher --game --project <project> --headless --tilemap-script <file>` (`--game` is what loads the project)
runs one command per line and exits non-zero at the first failing line, or if the script ends with unsaved changes. `#`
starts a comment line. Names and paths are quoted; paths are relative to the project; cells are signed, +Y up. `layer`
arguments are an index or a quoted name. Tile commands act on the active tile set.

| Command | Effect |
| --- | --- |
| `new "map"`, `open "map"`, `save`, `close`, `undo`, `redo` | map and session |
| `tileset-new "set"`, `tileset "set"`, `import-sheet "sheet"` | create or activate a tile set, add tiles |
| `cell w h`, `tileset-cell w h` | cell sizes |
| `layer-add "name"`, `layer l`, `layer-remove l`, `layer-rename l "name"`, `layer-move l index` | layers |
| `layer-set l [sort layer order] [visible 0\|1] [collision 0\|1] [color r g b a]` | layer settings |
| `brush tile id\|"name"`, `brush terrain "name"` | brush |
| `paint x y ...`, `erase x y ...` | cells |
| `rect x0 y0 x1 y1`, `erase-rect x0 y0 x1 y1` | rectangles |
| `fill x y`, `erase-fill x y`, `pick x y`, `autotile x0 y0 x1 y1` | fill, pick, retile |
| `tile-rename id "name"`, `tile-draw id cell\|sprite`, `tile-remove id`, `tile-restore id`, `tile-remap id replacement` | tiles |
| `collision id none\|full`, `collision id polygon\|chain x y ...`, `collision-add id polygon\|chain x y ...` | collision (replace, add a shape) |
| `physics id [trigger 0\|1] [layers membership mask] [friction f] [bounce b]` | collision settings |
| `terrain-add "name" edges\|blob`, `terrain-remove "name"`, `rule "name" mask id`, `unrule "name" mask` | auto-tiling |
| `replace "set" id "set" id`, `refresh`, `update-sources [import]` | references and sources |
| `list`, `show x0 y0 x1 y1`, `diagnose` | print contents, tile IDs (at most 256 x 256) or problems |

Editor launch options for captures: `--tilemap-editor <.ttilemap|.ttileset>`,
`--tilemap-editor-tileset <.ttileset>`, `--tilemap-editor-collision on`.

## Limits

- The window's widgets and mouse handling have no automated test; the gate drives the session they call, including
  pointer strokes in cell coordinates.
- One map at a time; no stamps, multi-tile brushes, selection or copy/paste of cells, and no painting in the Scene view.
- The window has no button to retile a rectangle or to replace across tile sets (script only).
- Undo does not take back a pending sheet reimport: it stays and is written by the next Save. Close with Discard to
  drop it.
- Quitting the editor was not checked for an unsaved tilemap prompt.
- No managed C# tile editing API.
- Ctrl+S also saves the open scene, as it does in other asset editors.

## Verification (2026-11-30, Linux x64 Debug)

- BeefBuild of the engine workspace and `Player`: exit 0.
- `--tilemap-editor-test`: `D9b tilemap editor 143 checks RESULT PASS` (terrain format and rule choice, view, authoring,
  strokes, rectangle, fill, auto-tiling, layers, save refusals, changed source pictures, references, scene and prefab
  round trip, Scene-view picking, script).
- `--tilemap-test` 75, `--tileset-test` 133, `--sprite-editor-test` 110, `--sprite-asset-test` 95,
  `--sprite-atlas-test` 121, `--sprite-reference-test` 113, `--render2d-test`, `--image2d-test` and D1 `--frames 9000`
  (y=0.4800): PASS. `--physics2d-test`: 101 `RESULT PASS` lines (D9a recorded 102; this item changes no physics
  source, and the difference was not investigated), no `FAIL`, final `D3a RESULT PASS`, then the Debug teardown crash
  (exit 133 or 139).
- A script on a copy of `tests/fixtures/2d-suite-tilemap` (terrain, layer, brush, rectangle, paint, save, diagnose,
  list): exit 0. A copy whose tile set gained a terrain (format 1.1) exported, and the exported player with
  `--headless --frames 40000` passed D9a with `bits=41714A90`. The player must be rebuilt first: an older one refuses
  format 1.1.
- `tilemap-editor.png`: the window on a scripted copy of that fixture, collision overlay on.

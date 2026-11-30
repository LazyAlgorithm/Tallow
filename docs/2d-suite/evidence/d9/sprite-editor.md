# D9.5: the Sprite Editor

Sources: `Engine/src/Sprites/SpriteEditor.bf` (`SpriteEditorSession`, no UI), `SpriteEditorScript.bf` (script commands),
gate `SpriteEditorTest.bf`; window `Editor/src/Tools/SpriteEditorWindow.bf`. Formats: `sprite-sheet.md`,
`sprite-atlas.md`.

## Opening

Window > Sprite Editor; double-click a `.tsprites` or `.tatlas` in the Project panel; "Edit Sprites" on a picture.
Importing a picture opens `<stem>.tsprites` beside it, or starts one with a region per alpha island (not saved yet). A
sheet of that name belonging to another picture is refused. Opening a `.tatlas` also opens its first sheet when none is
open.

## Editing

- Slicing: manual, grid (cell size or count, offset, spacing, empty-cell skip) or alpha islands (merge distance, minimum
  size), with alpha threshold, name prefix and default pivot. Apply and Reimport keep region IDs (`sprite-sheet.md`).
- Canvas tools: Select (V; move, or resize by edges and corners), New Region (N), Pivot (P), Nine-slice (B). One drag is
  one undo step; Esc cancels it. Wheel zooms; middle drag or Space + drag pans; Ctrl+0 fits.
- Region panel: name, rectangle, pivot (with presets), nine-slice border. Delete removes the picked region.
- Removed regions: restore, choose the replacement references resolve to, or take the suggested one.
- Animations: add, rename, delete, loop; frames with region and duration, reorder, remove; playing preview.
- Atlas: create or open, page size, padding, extrusion, mip levels, rotation, trim, listed sheets; Save, Save and Pack;
  packed page view (hover names a region, click picks one of the open sheet's).
- Problems: an unreadable or resized picture, regions outside the picture or smaller than their border, animation
  frames that no longer resolve, and the last import's messages. Pack messages show in the Atlas panel.

## Saving and undo

- Nothing is written until Save (Ctrl+S), except that Pack saves the atlas definition and writes the cooked file. Pack
  reads sheets from disk, so it refuses while the open sheet is unsaved.
- Every sheet command is one undo step (64 steps, 32 MiB of snapshots). Undo never frees an ID that may be in a saved
  file: a saved region absent from the snapshot stays as a removed record.
- Opening or importing over unsaved sheet changes asks Save / Discard / Cancel, as does closing the sheet or window.
- Atlas edits have no undo; Discard closes the atlas without saving.

## Headless commands

`TallowLauncher --project <project> --headless --sprite-script <file>` runs one command per line and exits non-zero at
the first failing line, or if the script ends with unsaved changes. `#` starts a comment line. Text with spaces is
quoted. Relative paths resolve from the script's folder. Rectangles are texels with a bottom-left origin.

| Command | Effect |
| --- | --- |
| `import "picture"` / `open "sheet"` | open a sheet |
| `slice manual\|auto\|grid cell W H\|grid count C R` `[alpha n] [merge n] [min n] [offset X Y] [spacing X Y] [empty keep\|skip]` | slice |
| `prefix "p"`, `default-pivot x y` | slicing settings for the next `slice` |
| `reimport`, `ppu v`, `undo`, `redo`, `save` | sheet |
| `add "name" x y w h`, `rect id x y w h`, `rename id "name"` | regions |
| `pivot id x y`, `border id l b r t` | pivot, nine-slice |
| `remove id`, `restore id`, `remap id replacement` | removal and redirects (0 clears) |
| `clip "name" loop\|once id:seconds ...`, `unclip "name"` | animations |
| `atlas "file.tatlas"` | open or create, and add the open sheet |
| `atlas-set [size n] [padding n] [extrude n] [mips n] [rotation allow\|never] [trim 0\|1 alpha]` | atlas settings |
| `atlas-remove "sheet"`, `pack` | atlas sheets, save and cook |
| `list`, `diagnose` | print regions and clips, or problems |

Editor launch options for captures: `--sprite-editor <.tsprites|picture|.tatlas>`, `--sprite-editor-atlas <.tatlas>`,
`--sprite-editor-select <region id>`, `--sprite-editor-view atlas`.

## Limits

- The window's widgets and mouse handling have no automated test; the gate drives the session they call, including
  pointer drags in picture coordinates.
- One sheet and one atlas at a time; no multi-region selection or copy/paste of regions.
- The animation preview fits each frame to its own rectangle; it does not align frames by pivot.
- Quitting the editor does not ask about unsaved sprite changes (nor does the Image Editor).
- Ctrl+S also saves the open scene, as it does in other asset editors.

## Verification (2026-11-30, Linux x64 Debug)

- Workspace build: exit 0.
- `--sprite-editor-test`: 110 checks PASS.
- Regressions: `--sprite-asset-test` (95), `--sprite-atlas-test` (121), `--sprite-reference-test` (113),
  `--tileset-test` (133), `--render2d-test`, `--image2d-test` and the D1 `--frames 9000` run (y=0.4800): PASS.
- A script on a generated 256x128 picture (import, naming, pivots, border, animation, remap, pack), replayed from a
  fresh copy, wrote byte-identical `.tsprites`, `.tatlas` and `.tatlasc` files.
- Editor captures of that sample: `sprite-editor.png` (picture, picked nine-slice region, removed region),
  `sprite-editor-atlas.png` (packed page, animation and atlas panels; captured with the panels above them hidden in a
  temporary build so they fit the window).

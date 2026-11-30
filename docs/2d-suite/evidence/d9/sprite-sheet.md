# D9.1: sprite sheet assets

Sources: `Engine/src/Sprites/SpriteSheet.bf`, `SpriteSlicer.bf`, gate `SpriteSheetTest.bf`.

## Model

A `.tsprites` file names one picture, relative to its own folder (no `..`, absolute or drive paths), and holds:

- regions: `uint32` ID, unique name, rectangle in texels with a bottom-left origin (as `SpriteRendererData.region`),
  normalized pivot, nine-slice border (left, bottom, right, top), pixel hash, `manual` flag;
- retired regions: the same record plus a redirect ID (0: none);
- frame animations: name, loop flag, (region ID, seconds) frames;
- pixels per unit, the next ID and the slicing settings a reimport repeats.

IDs are per sheet, start at 1 and are never reused. At most 4096 live regions, 65536 live plus retired records,
16384 texels per side and 128 bytes per name.

## File format 1.0

Line-based text starting `tsprites 1 0`; header lines, then `region`, `retired` and `clip` ... `frame` ... `end`.
Any other version, major or minor, is refused, as are unknown lines. A failed parse changes nothing. Saving is atomic,
refuses text that would not load, and is deterministic (ID order, round-trip floats). Loading goes through
`AssetPack`, so it works loose and packed.

## Slicing

- Grid: cell size, or column and row count, with offset and spacing; whole cells only, row by row from the top-left;
  empty cells (no alpha above the threshold) are skipped unless turned off.
- Auto: bounding boxes of 8-connected texels above the alpha threshold; overlapping boxes and boxes within the merge
  distance join; boxes below the minimum size in both directions are ignored and counted; reading order by rows.
- Manual: regions are only added, re-cut, renamed and removed by hand.

## Reimport

Old and new rectangles are compared from the picture's top-left corner. Each sliced region is matched, in order, by:

1. same pixels in the same place;
2. same pixels elsewhere (identical copies pair in ID and reading order);
3. same place (edited pixels);
4. overlap (intersection over union) of at least 0.5, best first.

Matched regions keep ID, name, pivot and border. Unmatched ones are retired. A retired region returns under its old ID
only with its own pixels. Remaining slices get new IDs and names that no region or retired record uses.

Hand-cut regions are never moved or removed, and suppress the slice they came from. A region removed by hand stays
removed: its pixels, or new pixels in its place (reported), are not sliced again until `Restore`.

An edit that changes pixels and moves a sprite so that it overlaps its old place by less than half cannot be matched:
it is reported as removed plus added, and `Remap` points the old ID at the new one.

## References and diagnostics

`Resolve(id, savedName)` returns `Ok`, `Renamed` (same ID, new name), `Remapped` (retired with a redirect), `Removed`
(with a suggested replacement when a live region has the same name or pixels) or `Unknown`. Every status but `Ok`
carries a message. `Diagnose` lists regions outside the picture, borders that no longer fit and animation frames whose
region is gone.

## Verification (2026-11-30, Linux x64 Debug)

- `BeefBuild -workspace=<repo> -config=Debug -platform=Linux64`: passed, no warnings from `src/Sprites`.
- `TallowLauncher --game --project <repo>/tests/fixtures/2d-suite-baseline --headless --sprite-asset-test`:
  `D9.1 sprite-sheet 95 checks RESULT PASS`.
- Same launcher: `--frames 9000` D1 PASS (y=0.4800); `--render2d-test` and `--image2d-test` all PASS.

The launcher adds an `engine =` line to the fixture's `project.tallow` when run; it was reverted.

Not covered here: packed-build read of a `.tsprites` file (D9.2/D9.3), editor UI (D9.5).

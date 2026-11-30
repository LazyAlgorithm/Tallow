# D9.2: sprite atlas packing

Sources: `Engine/src/Sprites/SpriteAtlas.bf` (formats), `SpriteAtlasPacker.bf`, gate `SpriteAtlasTest.bf`.
Sheet and region contract: `sprite-sheet.md`.

## Definition `.tatlas` 1.0

Text. Header lines in this order, then the sheets (`.tsprites` paths inside the definition's folder, unique, kept in
ordinal order):

```
tatlas 1 0
size 2048          # largest page side: power of two, 16..8192
padding 2          # clear texels between blocks, 0..256
extrude 1          # edge texels repeated outwards, 0..64
mips 0             # mip levels that must stay clean, 0..6
rotation never     # never | allow (90 degrees clockwise)
trim 0 0           # on/off, alpha threshold 0..254
sheet "hero.tsprites"
```

(The comments are not part of the format.) Other versions and unknown lines are refused; a failed parse changes nothing.

## Cooked atlas `.tatlasc` 1.0

`<definition>c`, binary, little endian, CRC-32 trailer; layout in the `SpriteAtlas` doc comment. It holds the settings,
sheet paths with pixels per unit, RGBA8 pages (top row first, deflated when smaller) and entries sorted by
(sheet, region ID). Limits: 256 sheets, 256 pages, 16384 entries, 2^28 texels. Any other version, a bad checksum or any
out-of-range value is refused and changes nothing. Loading uses `AssetPack`, loose or packed.

An entry has the region's name and pixel hash, page, occupied `rect` (bottom-left origin; sides swapped when rotated),
`rotated`, `trim` (stored part: offset from the untrimmed region's bottom-left, upright size), untrimmed size, pivot and
border. Consumers use `PagePoint(s, t)` for page texels and `LocalPoint(s, t)` for pivot-relative texels, with s right
and t up across the stored part, so rotation and trim need no other handling.

## Packing

- Skyline bottom-left; items sorted by height then width (longest then shortest side when rotation is allowed), ties by
  sheet and region ID. `never` stores every region upright; `allow` turns one only when its top ends lower, or equally
  low and further left.
- Each page is the smallest power-of-two size (area, then squarest, then wider) holding all remaining regions; otherwise
  a largest-size page takes what fits and the rest spill to further pages.
- Block: the region with `extrude` repeated edge texels around it. With `mips n`, the margin is at least `2^n`, margin,
  block size and padding are multiples of `2^n` and blocks sit on that grid, so box-filtered mip texels up to level n
  that bilinear sampling inside a region reads belong to that region only.
- Trim keeps the box of alpha above the threshold (a clear region keeps one texel). Regions with a nine-slice border are
  never trimmed. The untrimmed origin, size and pivot are preserved.
- Output depends only on the definition, sheets and pictures (not the order sheets were added), loose or packed.

## Cooking, repacking and diagnostics

`SpriteAtlasPacker.Cook(definitionPath, report, error)` builds and atomically replaces the cooked file; on failure the
previous one stays. It refuses a missing sheet or picture, a picture whose size differs from the sheet's last import
(reimport first) and a region too large for a page (named). It reports and leaves out regions outside the picture or
with borders that do not fit, and reports pixels changed since import.

Against the previous cooked file it counts kept, moved, added, removed and renamed keys. Renamed and removed entries
carry the `SpriteSheet.Resolve` message (old name, remap or replacement advice); entries of a dropped sheet are listed.

## Verification (2026-11-30, Linux x64 Debug)

- `BeefBuild -workspace=<repo> -config=Debug -platform=Linux64`: passed, no warnings from `src/Sprites`.
- `TallowLauncher --game --project <repo>/tests/fixtures/2d-suite-baseline --headless --sprite-atlas-test`:
  `D9.2 sprite-atlas 121 checks RESULT PASS` (texel-exact upright, rotated, trimmed and paged entries; margins and
  padding; mip footprint; identical bytes on repeat, loose and from a mounted pack; IDs and pixels surviving reimport
  and repack; diagnostics; strict and damaged formats).
- Same launcher: `--sprite-asset-test`, `--render2d-test`, `--image2d-test` PASS; `--frames 9000` D1 PASS (y=0.4800).

Not covered here: drawing from an atlas, export inclusion and cooking during export (D9.3), editor UI and command-line
cooking (D9.5), Windows.

# D6a: layered image document (`.timage`)

Scope: the engine-side document model behind the 2D image editor. D6 was split in the progress plan;
paint tools (D6b), texture-format export settings (D6c) and the editor canvas/panels (D6d) remain open.

## Implemented

- `Engine/src/Image2D/ImageDocument.bf`
  - `ImageDocument`: canvas size, bottom-first `ImageLayer` list, stable layer IDs (`nextLayerId`),
    guides (`ImageGuide`), and `History` (`ImageHistory`).
  - `ImageLayer`: raster (straight-alpha RGBA8, own size and canvas offset) or vector (editable source
    text kept for D7, never rasterized here). Visibility, opacity, blend (`Normal`/`Multiply`/`Screen`/
    `Add`) and offset are non-destructive `ImageLayerProperties`, applied only when compositing.
  - Edits: add raster/vector layer, `ImportRaster`, remove, reorder, set properties, and the pixel-edit
    bracket `BeginPixelEdit`/`EndPixelEdit` that tools use (`FillRect` is the first such tool). Each
    edit is one undo step; unchanged or off-layer pixel edits record nothing.
  - Undo/redo: linear history with a byte budget (default 512 MiB, oldest steps dropped). Pixel edits
    store before/after of the touched rectangle only. Layer add/remove moves the layer object between
    document and history (no pixel copy). Dirty tracking against the save point.
  - `Composite`: W3C separable blend + source-over per visible raster layer, one float row at a time
    (no float canvas). Fully transparent results are written 0,0,0,0.
  - `ExportPng`: flatten, encode with the existing native PNG encoder, atomic replace.
  - Format 1.0, little endian: `TIMG`, u16 major/minor, canvas, next ID, guides, layers (id, kind,
    visible, blend, reserved, opacity, offset, size, name, importedFrom, vectorSource, u64 pixel byte
    count, raw pixels), trailing CRC-32. Load refuses bad magic, future major **or minor** (no
    unknown-field preservation yet), checksum mismatch, truncation, trailing bytes, out-of-range sizes/
    enums/opacity, duplicate or out-of-range IDs, and leaves the open document unchanged on refusal.
    Saving a reopened document is byte-identical.
  - Save goes through `AtomicFile` (temporary + one rename). `RecoverInterruptedSave` runs on every
    `Load`: destination valid → discard `<path>.tallow-save-*` temporaries; destination absent →
    promote the newest complete, valid temporary; destination present but damaged → touch nothing and
    report. Single writer per document is assumed (same as scene documents).
  - `ImportRaster`: decodes PNG/JPG/TGA/BMP through `tn_image_load` and keeps the decoded RGBA8 values
    exactly (no premultiply, colour-space change or resampling), including colour under alpha 0. The
    source file is only read; its path is recorded in `importedFrom`.
- `Engine/src/Image2D/ImageDocumentTest.bf`, run from `TallowLauncher --image2d-test` (no project).

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test                                                 # D6a image-document RESULT PASS, exit 0
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

The gate covers: blend arithmetic with known answers; a 16-step multilayer history (adds, fills with
edge clipping, opacity/blend/offset, reorder, vector layer, remove, hide/show) undone to empty and
redone with the composite compared at every step; redo-branch drop; no-op edits; history budget;
save/reopen identical layers, guides and pixels; byte-identical re-save; exported PNG equal before and
after reopen and equal to the composite; deterministic export bytes; dirty state across undo/redo of
the save point; every preflight refusal; a killed save (partial temporary) leaving the committed bytes
and pixels; promotion of a complete interrupted first save and removal of a stale one; refusal to touch
a damaged destination; no temporaries left by a real save; exact non-destructive PNG import.

### D6 reference canvas (docs/2d-suite/baseline.md)

2048×2048 RGBA8, four visible raster layers (64 MiB raw pixels, blend modes Normal/Multiply/Screen/
Add, opacity 0.75–0.90), one 512×384 undo stroke per layer, one hidden vector layer. Built, saved,
exported, freed, then reopened, composited and compared with the exported PNG: **equal**.

```
D6a reference-canvas history 14 steps 70 MiB
D6a reference-canvas 2048x2048 4 raster + 1 hidden vector: file 64 MiB, rss start 21 MiB end 134 MiB,
    peak 156 MiB (start peak 21 MiB), build+save+export 953 ms, total 2092 ms
```

Peak is process VmHWM after resetting it through `/proc/self/clear_refs` (Linux only; other hosts print
-1). The history figure counts each added layer's pixels conservatively (they are held only after an
undo of the add).

## Known limits / remaining

- Pixel data is stored uncompressed (64 MiB file for the reference canvas); compression is a later
  format minor once unknown-field preservation exists.
- 16-bit PNG sources are decoded to 8 bits by `stb_image`; D6c import now reports it (`export.md`).
- D6b (done, `tools.md`): selection, move/transform, brush, eraser, fill, line/shape, colour picker/palette,
  alpha editing, canvas resize/crop on the pixel-edit bracket with undo.
- D6c (done, `export.md`): export settings in the document (format 1.1, unknown-field preservation), PNG/TGA/BMP/JPG export with `.import` metadata.
- D6d: editor tool window: canvas with zoom/pan, guides, tool palette, layer panel, open/import from
  the asset browser; windowed screenshot.

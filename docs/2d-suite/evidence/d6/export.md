# D6c: export settings and texture formats

Scope: per-document export settings and export to the picture formats the engine loads as textures. Builds on
D6a (`document.md`) and D6b (`tools.md`); the editor window (D6d) remains.

## Implemented

- `Engine/src/Image2D/ImageExport.bf`
  - `ImageExportFormat`: PNG, TGA (RLE, alpha), BMP (32-bit v4 header, alpha), JPG (quality 1..100, no alpha):
    the `TextureImportSettings.IsPicture` formats minus float HDR/EXR. The build's compressed `.ktx` copies are
    still made from the exported picture by the existing build step, honouring its `.import`.
  - `ImageExportSettings`: format, destination path (relative to the document folder; empty = beside it, named
    after it), JPEG quality, write-`.import` switch and the texture options (`filter`, `wrap`, `mipmaps`,
    `compression`, `fullResolution`, `virtual`). Stored as `key = value` text; unknown keys kept in `extra`.
  - `SetExportSettings` is one undo step (`ImageExportSettingsEdit`; unchanged settings record nothing), so the
    document becomes dirty.
  - `ExportAs(path, format, quality)` flattens and encodes in memory, then `AtomicFile` replaces the destination;
    JPG export of a canvas with transparency adds a warning. `ExportPng` now goes through it.
  - `Export(documentPath)` uses the document's settings, creates the destination folder, writes the picture and
    then `<picture>.import`: known texture keys are replaced, every other line of an existing `.import`
    (keys, comments) is kept; `TextureOptionsFor.Forget` drops the engine's cached options.
- `native/tallow_native.cpp`: `tn_image_encode` / `tn_image_free_encoded` (stb_image_write to memory).
- `ImageDocument.bf`, format **1.1**: before the CRC, `u32 chunkCount` + chunks `{tag[4], u32 bytes, data}`;
  `EXPT` holds the export settings. Later minors add only chunks or keys: a future minor now loads, unknown
  chunks are kept byte for byte and written back, unknown `EXPT` keys likewise. A future major is still refused;
  1.0 files load with default settings and are written back as 1.1. Duplicate `EXPT`, bad known values or a chunk
  past the end are refused with the open document unchanged. `Serialize` reserves its exact size (without it the
  extra bytes pushed the 64 MiB reference-canvas list over a growth step: peak 221 MiB instead of 156 MiB).
- `ImportRaster(..., warning)`: a 16-bit PNG source (IHDR bit depth) logs and returns a diagnostic that the layer
  keeps 8 bits per channel (high byte, `stb_image`); the source file is untouched. `SourceBitDepth` is public.
- `Engine/src/Image2D/ImageExportTest.bf`, run inside `TallowLauncher --image2d-test`.

## Commands and results (Linux x64, 2026-11-30)

```
cmake --build build/native --target tallow_native                            # PASS
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test
    # D6b image-tools RESULT PASS; D6c image-export RESULT PASS; D6a image-document RESULT PASS; exit 0
    # D6c jpg q95 reimport: mean abs error 1.73, max 12
    # D6a reference-canvas ... peak 156 MiB (158 MiB measured on the D6b commit, same host)
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

The D6c gate covers: settings change as one undo step with exact undo/redo, no-op change, save/reopen of every
setting, byte-identical re-save, version 1.1 header; a 1.2 document with an unknown chunk and key loaded, kept and
written back identically twice; a 1.0 document loaded and upgraded with identical layers; refusals (duplicate
`EXPT`, unknown format value, over-long chunk, future major) leaving the open document unchanged; a 3-layer
document (Normal/Screen/Multiply, partial and full transparency) exported to PNG, TGA and BMP and reimported
through `ImportRaster` equal to the composite in colour and alpha, with deterministic bytes; JPG transparency
warning and an opaque JPG q95 within mean error 4; `Export` defaults (beside the document, `.import` written),
settings-driven TGA into a new subfolder with `.import` read back by `TextureOptions.Parse` and an existing
`.import`'s unknown lines kept; save, reopen and re-export giving identical bytes, a reimport equal to the
composite and an unchanged `.import`; a generated 16-bit PNG diagnosed with high bytes kept and the source
unchanged, and no diagnostic for 8-bit.

## Known limits

- BMP: `stb_image` reads a BMP whose alpha is 0 everywhere as opaque; such canvases should export PNG/TGA.
- JPG is lossy and drops alpha by design (warned).
- Pixel data in `.timage` is still uncompressed; compression can now be a later minor (chunk) addition.
- D6d: editor window, export dialog and asset-browser open/import on this model.

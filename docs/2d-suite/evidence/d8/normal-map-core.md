# D8a: normal-map generation and tools (headless core)

Scope: tangent-space normal maps as ordinary `.timage` raster layers. Import metadata, colour space and compression
(D8b), 2D lights and sprite materials at runtime with samples and captures (D8c) and the editor window with lit
preview (D8d) remain. The document format is unchanged.

## Convention

- Canonical frame used by the API: +X right, +Y up the picture, +Z out of it.
- `NormalYConvention.OpenGL` (default, as glTF) stores +Y up in green; `DirectX` stores it down. Only
  `NormalMap.Encode`/`Decode` know the difference.
- Channel byte = `floor((v * 0.5 + 0.5) * 255 + 0.5)`; flat is (128, 128, 255). Values are linear data: nothing
  applies an sRGB curve. Because 128 is not exactly zero, flat decodes 1/255 off axis.
- The convention is a tool parameter. It is not yet stored in the document or the `.import` (D8b).

## Implemented

- `Engine/src/Image2D/NormalMap.bf`
  - Height from Rec.709 luminance or red (both scaled by alpha, so colour under alpha 0 is ignored) or from alpha;
    invert; Gaussian pre-smoothing; clamped or wrapping (tiling) sampling.
  - Alpha bevel: exact Euclidean distance to the nearest pixel with alpha below 128 (off the picture counts as
    transparent unless wrapping), linear or round profile over a width in pixels. Bevel 0 uses alpha as height.
  - Slopes are Sobel / 8 (exact on a linear ramp). `strength` is the pixel height of the full 0..1 range: a step of
    `1/strength` per pixel is 45 degrees.
  - `ImageDocument.GenerateNormalMap` (into a layer, selection-limited, Replace or Combine; source may be the
    target) and `AddNormalMapLayer` (from a layer or the visible composite).
  - Tools: `NormalBrushStroke` (paint a direction; flat flattens), `NormalEmbossStroke` (raise or dent relief and
    add its slopes), `NormalBlurStroke` / `BlurNormals` (vector blur, transparent pixels excluded),
    `RenormalizeNormals`, `FlipNormalGreen` (convert convention), `InspectNormals`.
  - Each tool is one undo step; a refusal or a stroke that touches nothing records none. Results are unit length.
  - `NormalMap.Inspect` counts non-unit and back-facing pixels and guesses the green convention from whether the two
    slope fields belong to one height field.
- `ImageTools.bf`: brush coverage (`StrokeCoverage`) is shared with the colour tools; their behaviour is unchanged.
- `Engine/src/Image2D/NormalMapTest.bf`, run inside `TallowLauncher --image2d-test`.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test
    # D8a normal-map: 185 checks, RESULT PASS; every earlier D6/D7 gate PASS; exit 0
TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000
    # D1 RESULT PASS y=0.4800; exit 0 (revert the engine-path line the launcher adds to the fixture's project.tallow)
```

The gate covers known 45-degree ramps in both axes and both conventions, clamped edges, invert, sources and refusals;
bevel chamfer, outline direction, round profile and equal slope along a diagonal; shift invariance when wrapping; dome
handedness and detection; every tool as one exact undo/redo step; selection and layer growth; and byte-exact normals
through save, reopen, PNG export and reimport.

## Known limits

- `.timage` flip, rotate and affine transforms (D6b) move pixels without rotating the vectors stored in them.
- Compositing normal layers with partial opacity or a blend mode does not renormalize; check the flattened result
  with `NormalMap.Inspect`, or use Combine / the normal tools instead of layer blending.
- `FlipNormalGreen` turns a flat green 128 into 127 (flipping twice is exact).
- Convention detection returns Unknown for flat, one-directional or ambiguous maps, and cannot tell a map generated
  with inverted height from a correct one.
- No editor controls, lit preview or runtime use yet.

## D8b partial: import keys (2026-11-30)

- Optional `textureKind = color|data|normal` and `normalY = opengl|directx` in `TextureOptions`, saved with a document's
  export settings and written to `.import`; omitted when unset, and then existing lines are kept on re-export. The
  texture inspector preserves them. A material's slot hint still wins over `textureKind`, which wins over the file name.
- The build skips compression for `textureKind = normal` and compresses `data` as linear.
- `normalY` is recorded only; nothing converts or diagnoses it yet.
- Linux x64: Debug BeefBuild, `--image2d-test` (D8a gate now 190 checks), `Tallow.Build` compile and D1 baseline PASS.
  The C# compression change has no runtime check yet.

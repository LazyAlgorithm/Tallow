# D6b: paint and canvas tools

Scope: the tools of the 2D image editor on the D6a document model (`docs/2d-suite/evidence/d6/document.md`).
Texture-format export settings (D6c) and the editor window/panels (D6d) remain open.

## Implemented

- `Engine/src/Image2D/ImageTools.bf` (`extension ImageDocument`, plus `ImageBrush`, `ImageAffine`, `ImagePalette`
  and the D6b undo steps).
  - **One undo step per tool.** `ImageHistory.BeginGroup`/`EndGroup` collect the edits a tool makes (layer growth,
    pixel edit, selection change) into one `ImageCompoundEdit`; a single edit is pushed as itself and an empty group
    records nothing. Pixel changes still use the D6a `BeginPixelEdit`/`EndPixelEdit` bracket (before/after of the
    touched rectangle only).
  - **Selection** (`ImageDocument.selection`, canvas-sized 0..255 coverage, null = nothing selected = act on
    everything): `SelectRect`/`SelectShape` (rectangle or antialiased ellipse, 4x4 samples), `SelectMask`,
    `SelectLayerAlpha`, `InvertSelection`, `Deselect`, modes Replace/Add/Subtract/Intersect. Recorded as a mask
    swap (`ImageSelectionEdit`); not saved in the `.timage` file, cleared on load. Selection coverage scales every
    paint, fill, alpha and transform tool.
  - **Brush / eraser**: round dabs spaced by `spacing * radius`, hardness 0..1 with a 1 px antialiased edge, stroke
    coverage is the maximum over dabs (no build-up past `opacity`), optional alpha lock (`preserveAlpha`). Eraser
    lowers alpha and keeps straight colour.
  - **Line / shape**: round-capped antialiased line; rectangle/ellipse filled or outlined.
  - **Fill**: `FloodFill` (4-connected or global, per-channel tolerance, all transparent pixels equal; the region
    takes the colour, scaled by selection) and `FillSelection` (source-over).
  - **Alpha editing**: `AdjustAlpha` Set/Multiply inside the selection, colour kept.
  - **Colour picker / palette**: `PickColor` from a layer or the composite (`CompositePixel`, the same arithmetic as
    `Composite`, now shared through `BlendPixel`/`ResolvePixel`); `ImagePalette` swatches + foreground/background,
    saved atomically as text `TPAL 1` (`fg`/`bg` lines, one `RRGGBBAA` per swatch), malformed files refused.
  - **Move / transform**: `TransformSelection` with any invertible affine — lift selected pixels (weighted by
    coverage), clear them, nearest-sample back source-over; the selection mask moves with them. `MoveSelection`,
    `FlipSelection`, `RotateSelection90`, `ScaleSelection`. With nothing selected, `MoveSelection` changes the
    non-destructive layer offset instead of pixels.
  - **Canvas resize / crop**: `ResizeCanvas(w, h, offsetX, offsetY)`, `Crop`, `CropToSelection`. Layers and guides
    shift; layer pixels are never cut, so crop is non-destructive and fully undoable. Selection is cleared.
  - **Layer growth**: painting or filling where a raster layer has no pixels grows it (transparent padding, within
    the canvas and `MaxSide`) via `ImageLayerGeometryEdit`, a buffer swap with no pixel copy, in the same undo step.
- `Engine/src/Image2D/ImageToolsTest.bf`, run at the end of `TallowLauncher --image2d-test`.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test      # D6b image-tools RESULT PASS, D6a image-document RESULT PASS, exit 0
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

Every tool call goes through a checker that snapshots the serialized document plus selection, requires exactly one
new undo step that changed something, undoes it (exact prior bytes) and redoes it (exact result bytes). Known pixel
answers cover each tool (radius/edge coverage, soft-brush no build-up, eraser keeps colour, alpha lock, selection
clipping, 1 px line, outline/filled shapes, contiguous/global/tolerance fill, alpha set/multiply, picker vs
composite everywhere, move/flip/rotate x4 exact/ccw/2x scale, unselected move as layer offset, crop equals the
sub-rectangle of the prior composite with guides shifted, growth outside a layer and its undo). No-op and off-canvas
tools record nothing. A 3-layer, 19-step sequence using every tool kind is undone to the empty document and redone
step by step with exact state at each step, then saved, reopened and exported: reopened composite == edited
composite == exported PNG pixels.

```
D6b reference-canvas tools 2048x2048: fill 380 ms, brush stroke 54 ms, select 139 ms, move 1024x1024 107 ms, history 96 MiB
```

(Debug build; the D6a reference-canvas peak, 157 MiB, is unchanged.)

## Known limits

- Transforms use nearest sampling (exact for moves, flips and quarter turns; no bilinear/high-quality resample yet).
- The selection is not saved in the document; palettes are separate `.tpal`-style text files.
- A transformed selection is clipped to the layer after growth to the canvas; pixels moved off the canvas are cut.

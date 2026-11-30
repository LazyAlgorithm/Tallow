# D7b: vector rasterization and export scales

Scope: drawing the D7a model. Editor vector tools and the text/font workflow (D7c) and the runtime
vector-renderer decision (D7d) remain open.

## Rules

- Output = (drawing + layer offset) × scale, per axis. A path paints its fill, then its stroke, source over;
  nodes paint bottom first.
- Curves are flattened in path space with Wang's bound, within 0.05 output px (divided by the transform's
  largest singular value), at most 4096 chords per segment.
- Coverage is antialiased and integer: vertices snap to 1/256 px, 16 sample rows per pixel, exact horizontal
  spans (0..4096 per pixel). Vertical positions therefore resolve to 1/16 px, horizontal ones to 1/256 px.
- Fill: nonzero or even-odd; an open path fills as if closed.
- Stroke: built in path space (so node transforms scale and shear it) as a union of segment quads, joins and
  caps, filled nonzero, so a translucent stroke does not darken where it overlaps itself. Joins at anchors are
  miter (from the exact curve tangents; bevel when miter length / width exceeds the limit), bevel or round;
  joins between the chords of one curve are always round. Caps are butt, round or square.
- A path whose segments all have zero length leaves a dot with round or square caps (square caps are
  axis-aligned in path space) and nothing with butt caps. A single-anchor path with no segment draws nothing.
- Layers: each vector row is resolved to RGBA8 and then blended like a raster layer with the same pixels, so
  layer opacity, blend mode and visibility behave identically. The layer offset moves the drawing.

## Export scales

- `scale` in the document export settings, range 0.0625..16, default 1. It is written only when it is not 1,
  so existing documents keep their bytes; it is an undo step like the other settings. The Image Editor's export
  settings popup edits it and shows the resulting size.
- Output side = floor(side × scale + 0.5), at least 1, at most 16384 (larger exports are refused). The
  transform uses output / canvas per axis, so the canvas always fills the output exactly.
- Raster layers are area-averaged with integer weights, premultiplied: exact at 1×, pixel repetition at
  whole-number upscales, blended between pixels at fractional scales.
- Export writes nothing when a visible vector layer with non-zero opacity cannot be read. The preview
  `Composite` skips such a layer.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test        # D6b/D6c/D6d, D7a, D7b vector-raster, D6a RESULT PASS, exit 0
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

`VectorRasterTest.bf` checks known pixels at 0.5×, 1× and 2×: rectangle and triangle coverage, fractional
edges, both fill rules, circle and ring areas and symmetry, huge off-canvas geometry, caps, joins (corner
areas, direction independence, miter limit), closed contours, translucent overlap, scaled and mirrored
strokes, zero-length dots; layer blend/opacity equality with raster twins, offset, canvas resize, visibility,
`CompositePixel` agreement; raster resampling and odd sizes; export at each scale after `.timage`
save/reopen (reimported pixels equal the composite, identical bytes), invalid and oversized scales, and
unreadable vector layers.

Composite CRC-32 of the gate's sample drawing, identical across repeated runs: 0.5× `B14E2FF0`,
1× `C1827991`, 2× `F757543F`.

## Known limits

- Colour and coverage blend in the stored (sRGB) space, as raster layers do.
- Two shapes sharing an edge can show a faint seam (independent coverage per shape).
- Determinism was verified on Linux x64 only; Windows output was not compared.
- Draw cost and the runtime-renderer decision: `runtime-decision.md` (D7d). The editor preview re-rasterizes vector
  layers on each composite.

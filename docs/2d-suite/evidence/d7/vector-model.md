# D7a: vector source model

Scope: the editable vector data behind `ImageLayerKind.Vector` layers. D7 was split in the progress plan:
rasterization at export scales (D7b), editor vector tools and the text/font workflow (D7c), and the runtime
vector-renderer decision (D7d) remain open.

## Implemented

- `Engine/src/Image2D/VectorDrawing.bf`
  - `VectorDrawing`: tree of `VectorNode` groups and paths (bottom first), stable node IDs (`nextId`, never
    reused) so editor selections survive undo.
  - Paths: cubic Bézier anchors (`VectorPoint`: position, in/out handles as offsets from the anchor,
    `Corner`/`Smooth`/`Symmetric`), open or closed. `VectorStyle`: fill on/off + RGBA, stroke on/off + RGBA,
    width, join (miter/round/bevel), cap (butt/round/square), miter limit, fill rule (nonzero/evenodd).
  - Every node has a `VectorAffine` in its parent's space; `WorldTransform` composes ancestors.
  - Edits: `AddPath`, `Delete`, `Group` (siblings only, keeps order, takes the topmost member's place),
    `Ungroup` (folds the group transform into each child; nothing moves), `TransformNode`, `MovePoint`
    (handles move with the anchor), `SetHandle`/`SetPointKind` (smooth keeps the opposite handle collinear at
    its own length, symmetric mirrors it, corner leaves it), `InsertPoint` (de Casteljau split; shape kept),
    `RemovePoint`.
  - Primitives: `Rectangle` (optional clamped corner radius), `Ellipse` (four cubic arcs, kappa 0.55228475),
    `Polygon` (regular or star with inner radius), `Line`.
  - `Bounds`: exact drawing-space curve bounds from the derivative roots of the transformed control points
    (geometry only, stroke width not included).
  - `Snap`: anchor snapping (drawing space, dragged point excluded) wins outright; otherwise per axis the
    nearest document guide or grid line within the threshold, guide winning a tie.
  - Text form `tvec 1` (format comment in the source): `next`, `group`/`path` lines with key/value style and
    optional `transform`, `p` point lines, `end`. Floats written round-trip exact (`R`), names quoted with
    `\" \\ \n` escapes. Parsing is strict and leaves the drawing unchanged on refusal.
- `ImageDocument` extension (same file): `ReadVector`, `EditVector` (parse → edit delegate → serialize; one
  `ImageVectorSourceEdit` undo step; serialized-identical or cancelled edits record nothing) and
  `SetVectorSource` (must parse). The `.timage` format is unchanged: the layer's `vectorSource` string is
  stored verbatim, so documents with older placeholder text still load and save; only an edit refuses them.
- `Engine/src/Image2D/VectorDrawingTest.bf`, run inside `TallowLauncher --image2d-test`.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test        # D6b/D6c/D6d PASS, D7a vector-model RESULT PASS, D6a PASS, exit 0
TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

The gate covers: a sample using every feature (rounded rect, ellipse with an inserted point, star, line,
nested groups with rotate/translate/scale, escaped names, every join/cap/rule) serialized → parsed →
serialized identically with exact floats and identical drawing-space anchors; empty source; `.timage`
save/reopen keeping the source byte for byte; vector layers still contributing no pixels to `Composite`;
30 malformed sources refused (header, future/zero version, next, duplicate/zero/out-of-range IDs, unbalanced
blocks, empty path, NaN/inf/out-of-range numbers, short/long point lines, unknown kinds/keys/joins, negative
width, miter < 1, bad colour, unquoted/unterminated names, nodes inside paths, style keys on groups, short
transform, unknown keyword) with the drawing unchanged; 64-deep nesting accepted, 70 refused; CRLF and
indentation accepted; primitive geometry (rect corners, radius clamp, ellipse anchors, circle error < 0.03,
star radii, polygon minimum); exact ellipse and arch bounds; handle constraints; split-curve error < 1e-3;
group/ungroup order, refusals, quarter-turn transform folding with exact positions, group bounds; snapping
precedence, exclusion and off. Document history: ten vector edits each one exact undo/redo step, walked
back to the start and forward again, no-op/cancelled edits record nothing, raster/unparseable/future-version
sources refused unchanged, save/reopen byte-identical.

## Known limits / remaining

- Unknown keys and future `tvec` versions are refused rather than preserved; D7b/D7c may add preservation if
  the format gains fields.
- D7b: rasterize vector layers in `Composite`/export at chosen scales (fill rules, strokes with joins/caps).
- D7c: editor vector tools (pen/handles, shapes, group/transform, snapping toggles) and text-to-path or a
  documented font workflow.
- D7d: measure draw cost and decide whether a runtime vector renderer is in scope.

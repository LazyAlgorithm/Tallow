# D7c: vector tools in the image editor

Scope: editing the D7a model, drawn by D7b, from the Image Editor tab and its headless `ImageEditorSession`
(`Engine/src/Image2D/ImageVectorEditor.bf`, window panels in `Editor/src/Tools/ImageEditorVector.bf`). The
runtime vector-renderer decision (D7d) remains open.

## Editing rules

- Every command, canvas drag or held slider on a vector layer records one undo step (one
  `ImageVectorSourceEdit`). While dragging, the layer's source is rewritten from its text at the press, so the
  canvas shows the real rasterized result. Cancelled drags, clicks that change nothing and unchanged values
  record nothing. An edit whose result could not be parsed back (out of range) is dropped.
- `+ Vector` adds an empty vector layer. Vector tools refuse raster layers and unreadable vector sources, which
  stay byte for byte as they were; raster paint tools keep refusing vector layers.
- Tools (keys): Select Object (O), Edit Points (A), Pen (P), Rectangle with corner radius (R), Ellipse (C),
  Polygon / Star (Y, drawn from the centre), Line (N). Delete/Backspace deletes the selected anchor (Edit
  Points) or objects; Enter/Escape ends the pen path; Ctrl+A selects every top-level object.
- Select Object: topmost fill or outline within 6 screen px; a click takes the outermost group, Ctrl the path
  inside, Shift toggles. Dragging moves the selection.
- Edit Points: drag anchors and the selected anchor's handles; Ctrl-click a curve inserts an anchor without
  changing the shape; Ctrl-drag an anchor pulls a symmetric handle pair. The panel sets corner / smooth /
  symmetric (a bare corner made smooth gets handles along its neighbours), position, closed, insert and delete.
- Pen: click for a corner, drag for a symmetric curve point, click the first anchor to close.
- Objects panel: tree, group / ungroup (siblings only; grouping non-adjacent objects moves them together in
  draw order), delete. Transform: move, rotate, scale and flip about the selection's bounds centre; zero scale
  is refused.
- Style panel: fill, stroke, colours, width, join, cap, miter limit and fill rule of the selected paths (all
  paths of a selected group); it also sets the style of new paths.
- Snapping (6 screen px): Grid (canvas pixels), Guides, Anchors. Grid and guides are in canvas space, so they
  hold on offset layers. An anchor wins over guides and grid; moving objects snaps the selection's top-left
  corner. The grid is drawn when its spacing is at least 6 screen px.

## Text and fonts

There is no text-to-path conversion: a path has one contour, so glyphs with counters cannot be represented
faithfully. Use:

- **Text that changes or is localized:** runtime UI (`font-family: Fonts/Title.ttf`) or WorldText (`Font`),
  with a project `.ttf`/`.otf`. Keep it out of the image.
- **Lettering baked into art:** set the document canvas to the largest size needed, render the text at that
  size in an external tool, and use File > Import Picture as Layer. Export smaller variants with a scale of 1 or
  less (raster layers are area-averaged down; upscaling repeats pixels).
- **Editable vector lettering:** trace it with the pen or draw it as stroked paths with round caps. A counter
  needs its own path filled with the background colour.

Check the font's licence covers shipping the file or the rendered lettering.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test --image2d-vector-sample <scratch>/vector.timage
    # D7c vector-editor: 42 undo steps, 308 checks, RESULT PASS; D6a-D7b gates PASS, exit 0
TallowLauncher --editor --project <scratch copy of the baseline fixture> --image-editor <copy>/Assets/Art/vector.timage \
    --image-editor-vector 3 --frames 240 --screenshot docs/2d-suite/evidence/d7/editor-vector.png
TallowLauncher --game --project $PWD/tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact/enter/exit/ray/hierarchy, starts=1; D3b5 managed-authoring PASS
```

The "C# compilation failed" banner in the screenshot comes from the scratch fixture copy, which cannot resolve
the engine's managed build project from there.

![Edit Points on a pen path](editor-vector.png)

`ImageVectorEditorTest.bf` runs the commands the window calls: each shape, selection and nested-group moves,
group/ungroup, transforms, style and slider preview, anchor/handle/insert/delete/kind/close edits, pen
creation/close/undo, one-step-per-command with composite and source restored by the undo walk, redo-all,
save/reopen, cancel and no-op input, raster and unreadable-layer refusal, and grid/guide/anchor snapping on an
offset layer.

## Known limits

- Window mouse and keyboard handling was not driven interactively; the headless gate covers the session
  commands and the screenshot covers drawing the panels and overlay.
- No marquee selection, multi-anchor selection, on-canvas rotate/scale handles, shape constraint modifiers,
  object reordering, compound paths or boolean operations. The Move tool does not move vector layer offsets.
- Every drag move re-parses the drawing and recomposites the document; large drawings were not timed.
- Linux x64 only.

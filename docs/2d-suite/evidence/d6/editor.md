# D6d: image editor tool window

Scope: the editor tab for layered `.timage` documents, built on D6a (`document.md`), D6b (`tools.md`) and D6c
(`export.md`). This completes D6.

## Implemented

- `Engine/src/Image2D/ImageEditor.bf`: the headless model for the window.
  - `ImageEditorTool` lists the tools: rectangle/ellipse select, move, brush, eraser, fill, line, rectangle,
    ellipse and colour picker.
  - `ImageEditorSession` holds the document, its path, the active layer, tool options, palette, guide show/snap
    settings and the view (zoom 1/32..64 about a canvas centre).
  - Every window command is a session method:
    - New/Open, plus OpenRaster, which makes a picture a one-layer `<name>.timage` and leaves the picture
      untouched.
    - Save/Save As, Import Layer, Export and export settings.
    - Undo/redo.
    - Layer add/remove/order/visibility/blend/rename, and opacity preview with commit on release.
    - Guide add/move/remove, and snapping within 6 screen pixels.
    - Select all, deselect, invert, crop, canvas resize with an anchor, flip/rotate/scale, alpha set/multiply and
      selection fill.
    - Zoom at the cursor, zoom steps, pan, 100% and fit.
    - Pointer down/move/up.
  - A pointer drag applies its tool as exactly one undo step. Vector layers are refused with a status message.
  - New undoable edits: `ImageGuideEdit` and `ImageLayerRenameEdit`.
- `Editor/src/Tools/ImageEditorWindow.bf`: the "Image Editor" tab, docked in the asset centre dock.
  - Menu bar:
    - File: New, Open, Open Picture as Image, Save (Ctrl+S), Save As, Import Picture as Layer, Export (Ctrl+E),
      Export Settings.
    - Edit: Undo/Redo (Ctrl+Z / Ctrl+Y or Ctrl+Shift+Z), selection commands, fill, flip/rotate/scale.
    - Image: Canvas Size, Crop.
    - View: zoom, 100%, Fit, show/snap guides, add guide.
  - Tool palette with shortcuts (M V B E G L U I X, `[` `]`), per-tool options, foreground/background colours,
    swap, and palette swatches (click: foreground, right-click: background, middle-click: remove).
  - Canvas:
    - A checker background, and the composite uploaded only when the session revision changes.
    - Point sampling; a pixel grid at 1200% and above.
    - Guides, the selection bounds and a live drag preview for each tool.
    - Mouse-wheel zoom at the cursor; middle-drag or Space+drag pans.
  - Layer panel (top first): visibility, select, rename, opacity, blend, add/remove/up/down.
  - Guide list and export section (Export, Settings dialog with Apply / Apply and Export).
  - Dialogs: New, Canvas Size, path entry, and an unsaved-changes prompt (Save/Discard/Cancel) before New, Open or
    Close.
  - Status line: size, zoom, layer count, undo position, cursor pixel and the last message.
- Asset browser (`ProjectPanel.bf`):
  - Double-clicking a `.timage` opens it. It has an IMAGE badge, and + > Image creates one.
  - A picture tile's menu adds "Edit in Image Editor" and "Import as Image Layer".
  - Window > Image Editor opens the tab, and `--image-editor <path>` opens a document at startup.
- `Engine/src/Platform/ImGui.bf`: `IsItemDeactivated`, a UV-range `DrawImage` (no flip) and `Key.U`.

## Commands and results (Linux x64, 2026-11-30)

```
BeefBuild -workspace=... -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test --image2d-sample <scratch>/sample.timage
    # D6d image-editor 26 panel/tool steps, 233 checks
    # D6b/D6c/D6d/D6a ... RESULT PASS, exit 0
TallowLauncher --editor --project <scratch copy of the baseline fixture> \
    --image-editor <copy>/Assets/Art/sample.timage --frames 240 --screenshot editor-window.png
    # exit 0; the sample file is byte-identical afterwards (cmp)
TallowLauncher --game --project $PWD/tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact=True enter=True exit=True ray=True hierarchy=True starts=1
    # (the rewritten fixture project.tallow was reverted)
```

### Headless panel command tests (`ImageEditorTest.bf`)

- The sample is 96x64 with three raster layers. It is built with the commands the window issues: rename, fill
  tool, add layer, rectangle/ellipse tools, brush, line, eraser, rectangle select + move, ellipse select + fill
  selection, deselect, opacity slider (preview, then one commit), blend mode, hide/show, layer down/up, guides
  add/move and export settings.
- Each command must add exactly one undo step. Undoing them one at a time restores, at every step, the composite
  saved before that step. Undo-all followed by redo-all gives the final composite back.
- View: fit, zoom about the cursor keeps that canvas point under it, pan, and guide snapping.
- Picker sampling. Vector-layer refusal leaves the document and its history unchanged.
- Files:
  - Save, then export to TGA. The reimported pixels equal the composite, and `.import` holds the dialog's
    options.
  - Reopen gives equal pixels, and re-export is byte-identical.
  - A failed open keeps the current document.
  - OpenRaster is exact and leaves the source untouched.
  - ImportLayer is one undo step. So is remove, and undoing it restores the layer.

### Windowed screenshot

[editor-window.png](editor-window.png) is the 1920x1012 Vulkan editor showing the multilayer sample at 400%:
- Layers: Layer 3 (Multiply), Shapes at 75% and Background.
- Guides at x 50 and y 32.
- The tool palette with the brush options, the colour palette, and the export section (`tga -> editor-export.tga`).

The "C# compilation failed" banner comes from the scratch copy of the fixture, which has no `.tallow-csharp`
output. It is unrelated to the image editor.

## Remaining

- Native OS file dialogs: paths are typed, with the selected asset pre-filled.
- Editing vector-source layers in the window: they are shown and refused for raster tools.

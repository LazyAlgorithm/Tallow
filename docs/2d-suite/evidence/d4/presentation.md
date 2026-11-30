# D4c2: pixel-perfect reference-resolution presentation

Scope: the presentation half of D4c. Multiple cameras and 3D overlay composition (D4c3) and exported-player
verification with a plain texture (D4c4) remain.

## Implemented

- `CameraData` now carries the camera's `referenceWidth`/`referenceHeight`, a `letterbox` flag and the chosen
  `referenceScale`.
- `Camera.GetCameraData(width, height)` sizes a pixel-perfect camera's projection to its reference picture:
  - the orthographic half-height is `referenceHeight / (2 * referencePixelsPerUnit)` and half-width is
    `referenceWidth / (2 * referencePixelsPerUnit)`, so one reference texel is 1 / ppu world units; and
  - the projection's X and Y rows are squeezed to the largest whole-number scale `s = min(width / referenceWidth,
    height / referenceHeight)`, centring the reference box in the viewport. Each texel is then exactly `s` screen
    pixels either way, and the picture outside it is the scene's clear colour.
  - a picture smaller than the reference (`s < 1`) warns once and draws at normal resolution; `pixelPerfect` stays
    on, so sprite snapping is unaffected.
- `DrawScene` skips the sky for a letterboxed view, so the bars keep the clear colour instead of being covered by
  the fullscreen sky. (Post effects still run over the bars; 2D scenes normally turn them off.)
- The exported player (`GameApp`) and the editor's Game view pass the real picture size, so both present the same
  way. `GetCameraData(aspect)` keeps the old behaviour for editor previews and tests: no pixel size, no letterbox.
- ARCHITECTURE.md camera note updated.

## Verification

```
BeefBuild -workspace=... -config=Debug -platform=Linux64   # PASS (warnings only, pre-existing)
TallowLauncher --render2d-test                             # D4 PASS, D4b PASS, D4c camera-render PASS
python3 tools/gen_csharp_components.py build/component-catalog.tsv --check   # matches
TALLOW_ROOT=<worktree> TallowLauncher --game --project <baseline copy> --headless --frames 9000
    # D1 RESULT PASS y=0.4800, D3b5 PASS, exit 0
TALLOW_ROOT=<worktree> TallowLauncher --game --project <1600x900 letterbox copy> --frames 60 --screenshot ...
TALLOW_ROOT=<worktree> TallowLauncher --game --project <plain baseline copy> --frames 60 --screenshot ...
    # both 1600x900 Vulkan, exit 0, no bgfx validation errors
```

The `--render2d-test` D4c block now also checks: a 1600x900 picture presents a 320x180 reference at exactly 5x
with the reference box filling the picture; a 1366x768 picture picks 4x and letterboxes (a texel is 4 px and the
box corners land at 1280/1366 and 720/768); a picture smaller than the reference draws at normal resolution; the
aspect-only call has no pixel size to letterbox.

Windowed check (not committed): a copy of the baseline fixture at 1600x900 with an orthographic pixel-perfect
camera (reference 500x281, so 3x with bars) and one empty-texture 100x50 sprite drew only the white sprite, its
300x150 px extent exactly 3x the 100x50 texels and centred at the viewport centre, on black. The plain baseline
still renders its 3D scene (sky, cubes) unchanged.

## Remaining (D4c3, D4c4)

- Multiple cameras (priority/viewport/color-depth clear policy/target) and overlay composition with 3D views; the
  game still renders the scene's ViewCamera only.
- Exported-player verification with a plain texture: pixel alignment (covered here), stable overlapping
  layer/order/ID order and culling across an export.

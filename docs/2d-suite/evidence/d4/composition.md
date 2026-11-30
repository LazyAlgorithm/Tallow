# D4c3: multiple 2D cameras and overlay composition with 3D views

Scope: the camera-stack half of D4c. Exported-player verification with a plain texture (D4c4) remains.

## Implemented

- `CameraClearMode` (`ColorAndDepth`, `DepthOnly`, `None`) and three `CameraSettings` fields: `priority` (0), a
  normalized `viewport` (0, 0, 1, 1: x, y, width, height from the top left) and `clear` (`ColorAndDepth`). All are
  copied into `CameraData`, with `Overlay` (keeps the picture below) and `ClearFlags` (what its scene pass clears)
  helpers; `CameraData.ViewportPixels` maps the viewport to a clamped pixel rectangle.
- `Scene.ViewCameras` lists the active cameras in draw order: ascending priority; equal priorities newest object
  first, so the oldest active camera (the scene's `ViewCamera`) draws last, on top. `Scene.Cameras` and
  `ViewCamera` (streaming/audio viewpoint) are unchanged. An active `CameraOverride` (a cutscene's camera) still
  replaces the stack, as it did before.
- The player (`GameApp`) draws every active camera, each in its own `RenderView` (29 view ids apart, up to eight:
  the first at 10), clearing the window black first. Each camera renders at its viewport's pixel aspect, so a
  pixel-perfect camera letterboxes inside its viewport.
- Composition: every camera above the first sets `RenderView.Over`, so it draws into the base camera's HDR picture.
  Its scene pass clears only what `Camera.clear` says (color and depth / depth / nothing) inside its viewport — the
  bottom camera always clears both — skips the sky (an overlay keeps the picture below), and its tonemap scissors
  the viewport, presenting the stack. Scene, transparency, sprite and viewmodel passes use the viewport rectangle; a
  sub-window camera skips screen effects, bloom and post antialiasing (those work on the whole picture) and draws
  only its scene and tonemap.
- The editor Game view still previews the `ViewCamera` alone (its view-id blocks are taken); the player is the
  composition path.
- C# bindings/component catalog regenerated (`CameraClearMode`, `Priority`, `Viewport`, `Clear`). ARCHITECTURE.md
  camera note updated.

## Verification

```
BeefBuild -workspace=... -config=Debug -platform=Linux64   # PASS (warnings only, pre-existing)
TallowLauncher --render2d-test                             # D4, D4b, D4c, D4c3 camera-composition PASS
python3 tools/gen_csharp_components.py build/component-catalog.tsv --check   # matches
dotnet build Managed/Tallow.API/Tallow.API.csproj --no-restore --verbosity quiet   # PASS
TALLOW_ROOT=<worktree> TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800 contact=True enter=True exit=True ray=True hierarchy=True starts=1, D3b5 PASS, exit 0
```

The `--render2d-test` D4c3 block checks: camera defaults; priority order; equal priorities drawing the newest first
(the oldest, the ViewCamera, last/on top); a switched-off camera drawing nothing; `CameraData` carrying
priority/viewport/clear; full, half, inset and past-edge viewport rectangles in pixels; the clear flags and overlay
flag of all three modes; and a scene round trip plus hand-written fields.

Windowed check (not committed): a copy of the baseline fixture at 1600x900 with the 3D camera plus an orthographic
Sprites-only overlay camera (`priority 1`, `clear 1` = DepthOnly, `viewport 0.5 0 0.5 1`, `orthographicSize 1`) and
one empty-texture 100x50 sprite. The screenshot showed the baseline 3D scene (sky, ground, orange cube) with the
white sprite centred in the right half only, over the 3D picture, 60 frames on Vulkan, exit 0, no bgfx validation
errors.

## Limits and remaining

- The editor Game view previews only the `ViewCamera`; making it draw the stack needs more view-id blocks.
- A sub-window viewport skips screen effects, bloom and post antialiasing; full-window cameras are unchanged.
- D4c4 remains: exported-player verification with a plain texture (pixel alignment, overlapping layer/order/ID
  order, frustum culling across an export).

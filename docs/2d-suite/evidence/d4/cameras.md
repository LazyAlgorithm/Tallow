# D4c (part 1): camera render mask, pixel-perfect settings and sprite snapping

Scope: the camera-facing CPU/selection half of D4c. Reference-resolution presentation, multiple cameras and
exported-player verification remain D4c (see "Limits and remaining").

## Implemented

- `CameraRenderMask` (`Meshes`, `Sprites`, `Both`; legacy default `Both`) on `CameraSettings`, copied to
  `CameraData.renderMask`; `CameraData.SeesMeshes`/`SeesSprites` treat a default-built `CameraData` as both so the
  editor's own views and existing callers are unchanged.
- `RenderView.Render` skips renderer gathering, occlusion and instanced routing for a Sprites-only camera; `DrawScene`
  still clears the scene target but draws neither the sky nor any mesh/particle. `SpritePass.Gather` returns nothing
  for a Meshes-only camera. The mask is rendering-only: components stay in the Inspector, queries and serialization.
- Pixel-perfect camera settings: `pixelPerfect` (off), `referenceWidth` 320, `referenceHeight` 180 and
  `referencePixelsPerUnit` 100 on `CameraSettings`. `Camera.GetCameraData` marks a view pixel-perfect only for an
  axis-aligned orthographic camera; a tilted or perspective camera keeps its normal projection and warns once instead
  of being switched to orthographic (`CameraData.pixelPerfectIncompatible`).
- A pixel-perfect render camera's X/Y translation is quantized to the reference grid
  (`floor(v * ppu + 0.5) / ppu`, ties toward +infinity) in `CameraData.position`/`view`; the Transform is never moved.
- Sprite snapping: `Inherit` follows the camera's pixel-perfect flag, `Off` never snaps, `On` forces it. A snapped
  sprite's camera-relative pivot is quantized by `SpritePass.PixelSnapOffset` and the resulting offset is added to its
  render vertices only (`SpritePass.VertexPositionAt` in tests); Z, quaternion, scale and ECS data are untouched.
  `On` without a pixel-perfect camera warns once per sprite and draws unsnapped.
- C# bindings/component catalog regenerated (`CameraRenderMask`, three camera fields). ARCHITECTURE.md camera order
  notes the mask and snapping.

## Verification

```
BeefBuild -workspace=... -config=Debug -platform=Linux64   # PASS (warnings only, pre-existing)
TallowLauncher --render2d-test                             # D4 PASS, D4b PASS, D4c camera-render PASS
python3 tools/gen_csharp_components.py build/component-catalog.tsv --check   # matches
dotnet build Managed/Tallow.API/Tallow.API.csproj           # PASS
TALLOW_ROOT=<worktree> TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --frames 9000
    # D1 RESULT PASS y=0.4800, D3b5 managed-authoring PASS, exit 0
TALLOW_ROOT=<worktree> TallowLauncher --game --project <baseline copy> --frames 60 --screenshot ...
    # 1600x900 Vulkan, exit 0, no bgfx validation errors
```

The `--render2d-test` D4c block checks mask selection through `SpritePass.Gather`, axis-aligned orthographic
compatibility, perspective/tilt diagnosis, camera-grid quantization without Transform writes, snap rounding and
negative/tie values, Inherit/Off/On resolution, snapped vertex positions and scene persistence (hand-written and
saved scenes).

Windowed scratch check (not committed): a copy of the baseline fixture with `renderMask 2` (Sprites), an orthographic
camera and one empty-texture sprite drew only the white 100×50 sprite on the black clear at 1600×900 Vulkan; the
uncustomized baseline also ran 60 frames with its default Both mask, exit 0.

## Limits and remaining (D4c continued)

- Reference-resolution presentation is not done: the pixel-perfect camera does not yet render to a reference target,
  use `referenceHeight / (2 * referencePixelsPerUnit)` as its half-height, or integer-upscale/letterbox with a
  scale < 1 diagnostic.
- Multiple cameras (priority/viewport/color-depth clear policy/target) and overlay composition with 3D views are not
  started; the game still renders the scene's ViewCamera only.
- Exported-player verification with a plain texture (pixel alignment, stable overlapping order, culling) is not run.
- `CameraRenderMask` is written numerically in scene text (`field renderMask 2`), as the other new enums are.

# D8a: normal-map generation and tools (headless core)

Scope: tangent-space normal maps as ordinary `.timage` raster layers. Import metadata, colour space and compression
(D8b), 2D lights and sprite materials at runtime with samples and captures (D8c) and the editor window with lit
preview (D8d) have their own sections below. The document format is unchanged.

## Convention

- Canonical frame used by the API: +X right, +Y up the picture, +Z out of it.
- `NormalYConvention.OpenGL` (default, as glTF) stores +Y up in green; `DirectX` stores it down. Only
  `NormalMap.Encode`/`Decode` know the difference.
- Channel byte = `floor((v * 0.5 + 0.5) * 255 + 0.5)`; flat is (128, 128, 255). Values are linear data: nothing
  applies an sRGB curve. Because 128 is not exactly zero, flat decodes 1/255 off axis.
- The convention is a tool parameter; D8b below also records it in the document's export settings and `.import`.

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
- Editor controls, the lit preview and runtime use came in D8b–D8d.

## D8b: import metadata, colour space and compression (2026-11-30)

### Behaviour

- Optional `textureKind = color|data|normal` and `normalY = opengl|directx` in `TextureOptions`, saved with a
  document's export settings and written to `.import`; omitted when unset, and then existing lines are kept on
  re-export. The texture inspector preserves them.
- Normal tools, generation and green conversion set both keys when they change the topmost visible layer, in the same
  undo step. Edits to a lower layer leave the export settings alone.
- Load kind: material slot, then `textureKind`, then the file name. This holds for project-relative paths, direct
  loads and streaming cooking. Normal maps get renormalized linear mips from `tn_image_mips`.
- Build compression: normal maps are never compressed; `data` is passed to texturec with `--linear`.
- Diagnostics: export warns about DirectX green, non-unit or back-facing pixels and a convention that contradicts the
  slopes; loading and building report a slot that contradicts `textureKind`, and `normalY = directx`. Nothing converts
  pixels.

### Checks (Linux x64, Vulkan, RTX 3070)

```
BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal          # PASS
BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal   # PASS (the export copies it)
dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet    # 0 warnings, 0 errors
TallowLauncher --image2d-test                          # D8a normal-map: 208 checks; all D6/D7 gates PASS; exit 0
TallowLauncher --normalmap-render-test out.png         # D8b normal-render RESULT PASS; exit 0
python3 docs/2d-suite/evidence/d8/metadata-gate.py     # D8b metadata RESULT PASS; exit 0
TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000
                                                       # D1 RESULT PASS y=0.4800; exit 0
```

- `metadata-gate.py` exports a temporary copy of the D1 project with ten textures and checks, in the package, which
  get a `.ktx`, how its first smaller level was filtered, the kind stored in each `.tmips`, and both build notes.
- `NormalMapRenderTest.bf` compares maps exported by `ImageDocument.Export` with real tilted vertex normals under one
  directional light. `handedness-upright.png` is the upright case.

### Findings left unchanged

- **Mesh red is mirrored.** `fs_mesh.sc` (and `fs_mirror.sc`, same derivative cotangent frame) ignores the sign of
  `dot(n, cross(dp1, dp2))`, which is negative for camera-facing surfaces, so the tangent points against U. Green
  follows the OpenGL convention. A likely fix is `handed = dot(n, cross(dp1, dp2)) < 0 ? -1 : 1; tangent *= handed;
  bitangent *= -handed;` (untested). It changes how existing normal-mapped scenes look, so it was not applied; the
  render gate expects the current result (`MeshReadsRedMirrored`).
- **Data mips in `.ktx` are colour filtered.** The bundled texturec converts to linear light and back around its mip
  downsampling even with `--linear`: a black/white checkerboard averages to 188, not 128. The gate expects this
  (`TEXTUREC_FILTERS_DATA_AS_COLOUR`).
- Only Vulkan was rendered. Sprites are unlit until D8c, so the sprite green convention has no render yet: D8c must
  check it when sprites sample normal maps.

## D8c: runtime lit sprites (2026-11-30)

### Behaviour

- `Light2D` (managed handle included): `type` Global, Directional or Point; `color`, `intensity`, and for point lights
  `range` and `height`. Global lights add together. A directional light travels along its object's forward axis. A point
  light fades as `(1 - (d/r)^2)^2`; `height` lifts it off the sprite for the direction only. A light behind the
  sprite's plane gives nothing.
- `SpriteRenderer` with `unlit` off is lit by `Light2D` only. `normalMap` and `normalStrength` are optional; without
  them the material's normal map is used (strengths multiplied), and without either the sprite is flat. Rotation, flip
  and scale carry the normal frame.
- A view uses up to 16 directional and point lights: directional by ID, then in-frustum point lights nearest the camera.
  Extra lights are dropped with one warning.
- Unlit sprites keep their shader and batching. The editor picks `normalMap` as an image asset.
- The export build treats a picture used as a scene or prefab sprite's `normalMap` as a normal map.

### Checks (Linux x64, Vulkan, RTX 3070)

```
BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal          # PASS
BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
dotnet build Managed/Tallow.API/Tallow.API.csproj --no-restore --verbosity quiet        # 0 warnings, 0 errors
TallowLauncher --render2d-test                         # D4 gates and D8c sprite-light RESULT PASS
TallowLauncher --sprite-light-test "$PWD/tests/fixtures/2d-lit-sprites"
                                                       # D8c sprite-render RESULT PASS; exit 0
TallowLauncher --image2d-test                          # all D6/D7/D8a gates PASS; exit 0
TallowLauncher --normalmap-render-test out.png         # D8b normal-render RESULT PASS; exit 0
python3 docs/2d-suite/evidence/d8/metadata-gate.py     # D8b metadata RESULT PASS (now with a sprite-only map)
TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000
                                                       # D1 RESULT PASS y=0.4800; exit 0
TallowLauncher --game --project <copy of 2d-lit-sprites> --headless --frames 120       # exit 0, no warnings
```

- The render gate checks red and green handedness (also flipped and turned sprites), a point light, strength 0, a
  DirectX map reading upside down, no lights, GPU against `SpriteLighting.Shade`, and that 2D lights leave an unlit
  sprite and a mesh unchanged byte for byte. Sprite normals read red and green correctly (unlike meshes, see above).
- Captures `flat`, `sloped`, `detailed` and `all` are in `tests/fixtures/2d-lit-sprites/captures` (re-record with
  `--sprite-light-record`; `--sprite-light-captures <folder>` writes the current ones).

### Limits

- No shadows, specular or 3D lights on sprites. A lit sprite with no `Light2D` is black.
- Lit sprites with different normal maps, strengths or orientations do not share a batch.
- DirectX maps are not converted. Captures were recorded and compared on Vulkan only; other backends compile.
- Scene `Light2D` objects are authored with the inspector and gizmos; the image editor's preview lights (D8d) are
  separate view settings.

## D8d: image editor normal authoring and preview (2026-11-30)

### Behaviour

- Tools: Normal Brush (J; lean direction and tilt, tilt 0 flattens), Emboss (K; signed depth) and Normal Blur (H),
  with the brush settings. One drag is one undo step. Raster layers only.
- "Normal Map" panel: height source (selected layer, a layer or the visible picture), channel, strength, bevel and
  profile, smoothing, invert, wrap and green for new maps; new normal layer, or generate into the selected layer
  (replace or combine; not from the visible picture); blur, renormalize and flip green; inspection text; declare the
  export as an OpenGL or DirectX normal map.
- Painting, and combined or selected-area generation, use the green the document declares, else the one chosen for new
  maps.
- "Lit Preview" panel and View menu: off, side by side with the canvas, or lit only. Normals come from a chosen layer,
  else the topmost visible raster layer that is a valid normal map (a declared normal map: the topmost visible raster
  layer), else flat. Colour comes from the visible layers below it, a chosen layer or a picture file (only read); light
  grey where that is empty.
- Up to 16 directional and point lights, ambient and normal strength. Click a marker to pick a light; drag to place a
  point light or aim a directional one. Preview settings are not saved and have no undo.
- The preview is drawn on the CPU with `SpriteLighting.Shade` (as lit sprites), at most 384 pixels a side. It reads
  green in the map's convention; "As sprites read it" reads OpenGL, as runtime sprites do.

### Checks (Linux x64, Vulkan, RTX 3070)

```
BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal          # PASS
BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal   # PASS
TallowLauncher --image2d-test                          # D8d normal-editor RESULT PASS, D6-D8a PASS; exit 0
TallowLauncher --render2d-test                         # D4 gates and D8c sprite-light RESULT PASS
TallowLauncher --sprite-light-test "$PWD/tests/fixtures/2d-lit-sprites"   # D8c sprite-render RESULT PASS
TallowLauncher --normalmap-render-test out.png         # D8b normal-render RESULT PASS
python3 docs/2d-suite/evidence/d8/metadata-gate.py     # D8b metadata RESULT PASS (.NET 11 SDK on PATH)
TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000
                                                       # D1 RESULT PASS y=0.4800
```

- `ImageNormalEditorTest.bf` drives every panel command (one undo step each), the conventions, refusals, preview
  handedness, colour sources, lights and save/reopen on `ImageEditorSession`.
- `editor-normal.png`: `--image2d-test --image2d-normal-sample <copy>/Assets/Art/normal.timage`, then, on a scratch
  copy of the D1 project:
  `TallowLauncher --editor --project <copy> --image-editor <copy>/Assets/Art/normal.timage --image-editor-preview side --frames 240 --screenshot docs/2d-suite/evidence/d8/editor-normal.png`

### Limits

- The window's mouse and widget handling has no automated test; only the session commands and the screenshot do.
- The preview has no specular, shadows or sprite flip/rotation, and is not a GPU render.
- No normal-direction pick from the canvas.

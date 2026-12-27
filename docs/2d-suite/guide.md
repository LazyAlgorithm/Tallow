# Tallow 2D guide

2D games use the same scenes, GameObjects, components, C# scripts, audio, UI, input and export as 3D games. A scene
can mix both, on one object or on several. World XY with +Y up is the 2D plane; an orthographic camera looking along
+Z shows it.

Platform coverage differs. Read the [support matrix](#support-matrix) before choosing a target.

## Starting a 2D scene

- **File > New 2D Scene**, or **Create > 2D Scene** in the Project panel. It holds a pixel-perfect orthographic camera
  (320x180 at 100 pixels per metre) and one sprite with a `Rigidbody2D` and a `Collider2D`
  (`Engine/src/Scene/Scene2DTemplate.bf`).
- The launcher's **2D game** template makes a new project that opens on that scene.

## Editors

All are in the Window menu. The Project panel creates and opens their files. Each has a headless script form for
repeatable edits: `TallowLauncher --game --project <folder> --headless <switch> <script>`.

| Window | Edits | Opens from | Script switch | Usage and limits |
| --- | --- | --- | --- | --- |
| Image Editor | layered `.timage`, vector layers, normal maps | `--image-editor <path>`; *Edit in Image Editor* on a picture or document | — (`--image2d-export <document>` exports) | [raster](evidence/d6/editor.md), [vector](evidence/d7/editor-tools.md), [normal maps](evidence/d8/normal-map-core.md) |
| Sprite Editor | `.tsprites`, `.tatlas` | `--sprite-editor <path>`; *Edit Sprites* on a picture | `--sprite-script` | [guide](evidence/d9/sprite-editor.md) |
| Tilemap Editor | `.ttileset`, `.ttilemap` | `--tilemap-editor <path>`; double-click | `--tilemap-script` | [guide](evidence/d9/tilemap-editor.md) |
| 2D Animation | `.tanim2d`, controller preview | `--animation2d-editor <path>`; double-click | `--animation2d-script` | [guide](evidence/d10/editor.md) |
| 2D Rig & Animation | `.trig2d`, `.tmotion2d` | `--skel2d <path>`; double-click | `--rig2d-script`, `--motion2d-script` | [window](evidence/d11a/window.md), [rig](evidence/d11a/rig-editor.md), [motion](evidence/d11a/editor.md) |

Colliders are edited with handles in the Scene view
([colliders](evidence/d5/collider-handles.md), [physics debug](evidence/d5/physics-debug.md)).

## Importing pictures

| Input | Behaviour |
| --- | --- |
| `.png` | Loaded. 16-bit channels are reduced to 8 bits, with a warning. |
| `.jpg`, `.jpeg` | Loaded. No alpha. |
| `.tga` | Loaded. |
| `.bmp` | Loaded. A picture whose alpha is zero everywhere reads as opaque. |
| `.timage` | Tallow's layered document. Games draw the exported PNG, TGA, BMP or JPG (JPG drops alpha), up to 16384 pixels a side. |
| Aseprite, layered PSD, SVG, Tiled `.tmx`, Spine, DragonBones | **No importer.** Export flat pictures from the other tool and author sheets, tiles and rigs in Tallow. |

Settings live in `<picture>.import`, one `key = value` per line. Unknown keys are ignored.

| Key | Values | Note |
| --- | --- | --- |
| `filter` | `default`, `nearest` | |
| `wrap` | `repeat` (default), `clamp`, `mirror` | |
| `mipmaps` | `0`, `1` | |
| `compression` | `0`, `1` | Exports block-compress by default. Use `0` for pixel art that must match exactly. |
| `virtual`, `fullResolution` | `0`, `1` | texture streaming |
| `textureKind` | `color`, `data`, `normal` | |
| `normalY` | `opengl`, `directx` | Recorded only. A DirectX map is not converted. |

## Asset formats

All are project-relative. Cooked forms are made by the export.

| File | Holds | Versions | Contract |
| --- | --- | --- | --- |
| `.timage` | layers (RGBA8 and vector), guides, export settings; pixels uncompressed | 1.0, 1.1. A newer major is refused; unknown chunks are preserved | [document](evidence/d6/document.md), [export](evidence/d6/export.md) |
| vector layer source `tvec 1` | paths and shapes | other versions and unknown keys are refused | [model](evidence/d7/vector-model.md) |
| `.tsprites` | regions with stable IDs, pivots, borders, frame animations | strict | [sheets](evidence/d9/sprite-sheet.md) |
| `.tatlas` → `.tatlasc` | atlas definition → packed pages | strict | [atlases](evidence/d9/sprite-atlas.md) |
| `.ttileset`, `.ttilemap` | tiles, terrain, collision; chunked layered maps | tile set 1.1 adds terrain | [tile sets](evidence/d9/tile-set.md), [tilemaps](evidence/d9/tilemap-runtime.md) |
| `.tanim2d` | frame clips and events | strict | [runtime](evidence/d10/runtime.md) |
| `.trig2d` → `.trig2dc` | bones, slots, skins, meshes, constraints | strict | [skeletons](evidence/d11/runtime.md) |
| `.tmotion2d` → `.tmotion2dc` | skeletal keys, curves, events | strict | [motions](evidence/d11a/animation.md) |

`.tcontroller` state machines are shared with 3D; a 2D `Animator2D` uses the Base Layer.

## Components

| Component | Fields (C# names) |
| --- | --- |
| `Camera` (2D use) | `Orthographic`, `OrthographicSize`, `PixelPerfect`, `ReferenceWidth`, `ReferenceHeight`, `ReferencePixelsPerUnit`, `RenderMask`, `Priority`, `Viewport`, `Clear` |
| `SpriteRenderer` | `Texture`, `Region`, `SourceSize`, `Sheet`, `RegionId`, `RegionName`, `Atlas`, `DrawMode`, `Size`, `Pivot`, `PixelsPerUnit`, `Color`, `FlipX`, `FlipY`, `SortingLayer`, `SortingOrder`, `PixelSnapping`, `AlphaMode`, `Cutoff`, `TextureFilter`, `Unlit`, `Material`, `NormalMap`, `NormalStrength` |
| `Light2D` | `Type` (Global, Directional, Point), `Color`, `Intensity`, `Range`, `Height` |
| `Tilemap` | `Map`, `Atlas`, `Color`, `SortingLayer`, `SortingOrder`, `Collision`, `TextureFilter` |
| `Animator2D` | `Clips`, `DefaultClip`, `Speed`, `Controller`, `Update` |
| `Skeleton2D` | `Rig`, `Skin`, `Color`, `SortingLayer`, `SortingOrder`, `PixelSnapping`, `TextureFilter` |
| `Rigidbody2D` | `BodyType`, `Mass`, `GravityScale`, `LinearDamping`, `AngularDamping`, `AllowSleeping`, `ContinuousCollision`, `FreezeRotation` |
| `Collider2D` | `Shape` (Box, Circle, Capsule, Polygon, EdgeChain; polygons and chains up to 64 points), `Center`, `HalfExtents`, `Radius`, `Mass`, `IsTrigger`, `Membership`, `Mask`, `Friction`, `Bounciness`, `FrictionCombine`, `RestitutionCombine` |
| `Joint2D` | `Kind` (Fixed, Hinge, Slider, Rope, Spring), anchors, axes, angles, `Distance`, `Stiffness`, `Damping`, limits and motor, `CollideConnected` |

A `Rigidbody2D` simulates without a `Collider2D`: it falls, takes forces and joints, and touches nothing. Boxes,
polygons and chains that line up act as one surface, but a body moving more than half its thickness per fixed step
can still cover a little less ground over their joins.

A `SpriteRenderer` with a plain texture draws nothing until its `SourceSize`, `Region` or `Size` is set.

## C# API

The full reference is generated from `Managed/` (published at [tallowengine.com/api](https://tallowengine.com/api/)):
`python3 tools/generate_api_docs.py --kind csharp --output <folder> --commit <sha>`.

| Area | Members |
| --- | --- |
| Body actions | `Rigidbody2D.AddForce`, `AddImpulse`, `SetVelocity` (return `PhysicsActionError2D`), `LinearVelocity`, `AngularVelocity` (degrees/s) |
| Diagnostics | `ValidationError` and `SimulationStatus` on `Rigidbody2D`, `Collider2D`, `Joint2D` (`PhysicsAuthoringError2D`); `Rigidbody2D.NetworkSupport` |
| Scene | `SetGravity2D`, `RaycastHit2D` (closest solid 2D collider; never a 3D one) |
| Shared pose | `Transform.PhysicsPoseOwner`, `ResolvedPhysicsPoseOwner` |
| Callbacks | `OnCollisionEnter2D`/`Stay2D`/`Exit2D(Collision2D)`, `OnTriggerEnter2D`/`Stay2D`/`Exit2D`, `OnAnimationEvent` |
| `Animator2D` | `Play`, `CrossFade`, `Seek`, `HasClip`, current clip/state/frame, `NormalizedTime`, `StateTime`, parameters and triggers |
| `Skeleton2D` | bone position/rotation/scale, IK targets, constraint weights, attachments, draw order, `WorldToRig`, `ResetPose` |
| Components | generated handles for `SpriteRenderer`, `Light2D`, `Tilemap`, `Camera` and the other components above |

There is no managed API for editing tiles, and no managed status query for sprite references.

```csharp
using System.Numerics;
using Tallow;

public sealed class Jump : Script
{
    public override void OnCollisionEnter2D(Collision2D collision)
    {
        if (GameObject.TryGetComponent(out Rigidbody2D body))
            body.AddImpulse(new Vector2(0, 4));
    }
}
```

## Sample projects

In `tests/fixtures/`. Run a copy: the launcher writes your engine path into `project.tallow`.

```sh
cp -r tests/fixtures/2d-suite-mixed /tmp/mixed
export TALLOW_ROOT="$PWD"
dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project /tmp/mixed --engine-root "$PWD"
build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project /tmp/mixed --scene Scenes/MixedContent.tscene
build/Debug_Linux64/TallowLauncher/TallowLauncher --editor --project /tmp/mixed
```

| Project | Shows |
| --- | --- |
| `2d-suite-mixed` | the main sample: 3D and 2D on shared objects, UI art, lit sprite, tilemap, frame and skeletal animation, audio and input ([scenes](../../tests/fixtures/2d-suite-mixed/README.md)) |
| `2d-suite-baseline` | scripted checks: physics callbacks, playable 2D scene, animation events, skeleton posing, a 3D reference scene |
| `2d-suite-sprite-player` | sprites in an exported player |
| `2d-suite-tilemap` | tilemap drawing and collision |
| `2d-skeleton` | skins, meshes, constraints |
| `2d-lit-sprites` | `Light2D` and normal maps |

## Support matrix

Evidence is from [D13](evidence/d13/verification.md). "Not run" is not a pass.

| Target | Sprites, lights, tilemaps, skeletons | 2D physics | C# | Evidence |
| --- | --- | --- | --- | --- |
| Linux x64 | yes (Vulkan) | Rapier2D, Stampede2D | JIT, NativeAOT | run natively, editor and exports |
| Windows x64 | yes (Vulkan) | Rapier2D, Stampede2D | JIT run; NativeAOT not run | **Wine only**, not native Windows; editor not run |
| Web wasm32 | yes (WebGL 2) | Stampede2D (not run) | in the browser | headless Chrome |
| Android x86_64 | yes (OpenGL ES 3.0) | Stampede2D (not run) | NativeAOT | emulator only |
| Android arm64 | built | Stampede2D (not run) | NativeAOT | **never run** |
| macOS Intel x64 | unverified | Rapier2D, Stampede2D | unverified | **no host, not run** |
| iOS device and simulator | unverified | Stampede2D (not run) | unverified | **no host, not run** |
| macOS Apple silicon | unverified | not run | unverified | not a supported 2D target |

OpenGL on Linux is **not verified**: on the test host `--renderer opengl` started Vulkan.

### 2D physics on each platform

Two 2D physics engines are included. **Rapier2D** is in the Linux, Windows and macOS builds and is the default there.
**Stampede2D** is in every build and is the default on the web, Android and iOS, where Rapier isn't available.

A project that names Rapier2D in its settings has no 2D physics on the web or mobile: choose Stampede2D, or leave the
setting empty, for a game that ships there. The two engines don't move bodies identically.

## Other limits

- **Networking.** A Network Identity is all an object needs, as in 3D: `Rigidbody2D` motion is shared, predicted and
  corrected, sprites are drawn smoothed, and script changes to Sprite Renderers, Skeleton 2Ds, Light 2Ds, Animator 2Ds
  and tiles reach everyone, late joiners too. Lockstep works on both 2D engines. In lockstep, keep platforms that only
  the server's scripts move away from simulated bodies (as in 3D), and avoid Screen Edges 2D unless every machine sees
  the same picture.
- **Rendering.** A texture change breaks a sprite batch (use atlases); different normal maps do not batch. Lit sprites
  have no shadows or specular, ignore 3D lights and are black with no `Light2D`. No custom sprite shaders (a mesh
  shader draws magenta) and no overlay material or tint. Cameras filter meshes and sprites by renderer mask, not by
  object layer. `TextureFilter` Point showed linear filtering in a windowed Vulkan capture (not investigated). Linear
  filtering bleeds between touching sheet regions; extruded atlases avoid it.
- **Vector art** is for authoring. Games draw the exported picture. Identical output is verified on Linux only.
- **Physics.** A tilted or sheared object's planar collider is disabled. Pose followers are placed without velocity.
  A contact captured in the tick an object is destroyed can still arrive afterwards.
- **Animation.** Base Layer only, no frame blending, at most 16 transitions an update, negative speed plays as 0, no
  network sync. Skeletons are unlit with straight alpha; rig pictures do not reference sheets or atlases; constraints
  solve once; skinning is on the CPU for each camera; no additive motion, layers, masks or root motion.
- **Editors.** Widgets and mouse handling have no automated tests. Quitting does not ask about unsaved sprite,
  animation or image changes. The tilemap editor has no stamps, selections or Scene view painting.
- **Saving.** The first editor save of a hand-written scene may reorder component blocks once.

## Image Editor keys

A raster layer has Photoshop's tools and keys, a vector layer Illustrator's. Picking a layer switches between them.

| | Keys |
|---|---|
| Raster tools | V move, M marquee (again: ellipse), L lasso, W wand, C crop, I picker, B brush, E eraser, G fill (again: gradient), U shapes, J/K/H normal brush/emboss/blur |
| Vector tools | V select, A edit points, P pen, M rectangle, L ellipse, Y polygon/star, `\` line, I picker |
| Brush | `[` `]` size, 1-9 and 0 opacity, Shift-click a line from the last stroke, Alt-click picks a colour |
| Selections | Shift adds, Alt subtracts; Ctrl+A all, Ctrl+D none, Ctrl+Shift+I inverse |
| Edit | Ctrl+Z, Ctrl+Y or Ctrl+Shift+Z; Ctrl+X/C/V, Ctrl+Shift+C copy merged; Delete; Alt+Backspace fills with the foreground, Ctrl+Backspace with the background |
| Transform | Ctrl+T; Shift constrains, Alt scales from the centre; Enter applies, Esc cancels |
| Adjust | Ctrl+L levels, Ctrl+U hue/saturation, Ctrl+Shift+U desaturate, Ctrl+I invert |
| Layers | Ctrl+Shift+N new, Ctrl+J duplicate, Ctrl+E merge down, Ctrl+`[` `]` order |
| Objects | Ctrl+G group, Ctrl+Shift+G ungroup, Ctrl+`[` `]` arrange (with Shift: to the back or front) |
| Colours, view | X swap, D black and white; Ctrl+`+` `-` 0 1 zoom, fit, 100%; Space-drag or middle-drag pans |
| File | Ctrl+N, Ctrl+O, Ctrl+S, Ctrl+Shift+S, Ctrl+Alt+Shift+W export |

Arrows nudge with the Move and vector tools by 1 px, with Shift by 10.

## 2D Animation keys

| | Keys |
|---|---|
| Play | Space; Left and Right step a frame, Home and End jump |
| Pick frames | Ctrl-click, Shift-click, Shift+Left/Right, Ctrl+A |
| Edit frames | Ctrl+X/C/V, Ctrl+D duplicate, Delete, Alt+Left/Right move |
| View | O onion skin, F fit, Ctrl+wheel zooms the timeline |

## 2D Rig keys

| | Keys |
|---|---|
| Modes | 1 rig, 2 pose, 3 animate; F fits |
| Rig tools | R rotate, V move, T tip, B draw bone, A picture, E vertices, W weights; `[` `]` brush size; Delete |
| Picture tool | Shift frees the proportions, or snaps turning to 15 degrees |
| Weight brush | Ctrl subtracts, Shift smooths, Alt-click picks a bone |
| Animate | Space play, K key, Left/Right step a frame, Up/Down next key, Home/End, Alt+Left/Right nudge keys, Alt-drag copies keys |

Ctrl+S saves the open file or files, and Ctrl+Z and Ctrl+Y undo in the focused tab, not in the scene.

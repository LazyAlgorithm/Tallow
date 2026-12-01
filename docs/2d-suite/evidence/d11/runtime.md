# D11: 2D skeletal animation runtime and `Skeleton2D`

Sources: `Engine/src/Sprites/Rig2D.bf` (format, validation, cooking, loading), `Rig2DPose.bf` (hierarchy,
constraints, skinning), `Skeleton2D.bf` (component and runtime changes), gate `Skeleton2DTest.bf`. Drawing is in
`Engine/src/Render/SpriteRenderPass.bf` (`GatherSkeletons`).

D11 is the runtime only. Keyframe animation, the rigging editor and a posing API for C# belong to D11a.

## Rig asset

A `.trig2d` file is versioned UTF-8 text. Rig space is X right, Y up, in rig units; rotations are degrees
counterclockwise. `ppu` rig units are one metre.

```
trig2d 1 0
ppu <units per metre>
bone "<name>" "<parent or empty>" x y rotation scaleX scaleY length
slot "<name>" "<bone>" "<attachment or empty>" [color r g b a]
skin "<name>"
region "<slot>" "<name>" "<picture or empty>" uv u0 v0 u1 v1 at x y rotation size w h pivot px py
mesh "<slot>" "<name>" "<picture or empty>"
v x y u v ["<bone>" weight]...
tri a b c
ik "<name>" target "<bone>" mix m bend 1|-1 bones "<first>" ["<second>"]
transform "<name>" bone "<bone>" target "<bone>" mix rotate translate scale offset rotation x y
limit "<name>" bone "<bone>" range min max
```

- Order is fixed: bones, slots, skins (with their attachments), constraints. A bone's parent is declared before it.
- A bone's origin is its pivot and its +X axis runs along its length.
- A slot is one place in the draw order; slots draw in file order. A skin named `default` is required.
- `region` is a rectangle on the slot's bone, placed by `at` and its own pivot (0..1 of its size).
- `mesh` vertices are given in rig space at the setup pose, each with up to 4 bone weights. Weights are normalized to
  add up to 1; a vertex with none follows the slot's bone. `uv` has v = 0 at the picture's top.
- An empty picture draws white, tinted by the slot's colour.
- Limits: 256 bones, 256 slots, 64 skins, 128 constraints, 1024 attachments per skin, 4096 vertices and 24576 indices
  per attachment, 65536 vertices and 393216 indices per rig.
- Refused with a reason: another format version, unknown lines, unknown or repeated names, non-finite numbers, picture
  paths leaving the project, triangles naming missing vertices, weights on a bone with zero scale, and the constraint
  errors below. A failed compile changes nothing.

## Cooked form

`.trig2dc` sits beside the source: magic `TRG2`, format 1.0, the source's checksum, the compiled data and a CRC32.
The same source gives the same bytes (a byte order mark and carriage returns are ignored). Another version, a bad
checksum, truncation or content that fails the source rules is refused.

Loading reads through `AssetPack`, loose or packed. The cooked file is used when it matches the source or there is no
source; otherwise the source is compiled, and a damaged or unsupported cooked file is reported. Export cooks every
rig with the host player (`--cook-rigs2d <staging>`), stops on a rig that does not compile, and packs `.trig2d` as
text beside it.

## Pose

The setup pose, then runtime bone changes, then constraints in file order. A bone's rig transform is its parent's
times its own scale, rotation and translation. Each vertex is the weighted sum of its position under each of its bones
(linear blend skinning).

- `ik`, one bone: its +X axis turns to the target. Two bones (the second a child of the first): the second bone's tip
  (its length along +X) reaches the target, bending counterclockwise (`bend 1`) or clockwise (`-1`) in the first
  bone's parent space; out of reach, the chain points at it or folds. `mix` blends from the incoming rotation the short
  way round. The first bone must be evenly scaled at setup, and both need length.
- `transform`: takes the target's rotation, position and scale, each by its mix, plus the offsets (position offset in
  rig axes).
- `limit`: holds the bone's local rotation within a range of at most 360 degrees.
- A constraint may not target a bone it moves.

## `Skeleton2D`

An ECS component in the Rendering category: `rig`, `skin`, `color`, `sortingLayer`, `sortingOrder`, `pixelSnapping`,
`textureFilter`. C# gets these settings through the generated component bindings.

Beef runtime changes, all by name: `SetBonePosition/Rotation/Scale`, `ResetBone`, `SetIKTarget` (rig units, see
`WorldToRig`), `ClearIKTarget`, `SetConstraintWeight`, `ResetPose`, `SetAttachment` (`""` hides), `ResetAttachment`,
`MoveSlot`, `ResetDrawOrder`; read-back `BonePosition`, `BoneWorldPosition`, `WorldBounds`, `Evaluate`. Unknown names
and non-finite numbers return false. Changes hold across skin changes and rig reloads, are not saved with the scene,
and are dropped when play stops.

A skin swaps what each slot shows: the slot's attachment name is looked up in the chosen skin, then in `default`. An
unknown skin warns once and shows the default.

## Drawing

Skeletons draw in the sprite pass with `SpriteRenderer`s and tilemaps, in the object's XY plane. A skeleton sorts by
layer, order, depth and object ID as one object; its slots keep the pose's draw order inside it. It is culled by the
bounds of the posed vertices, so it is skinned each time a camera gathers it, in view or not. Each slot with an
attachment is one draw; neighbours sharing a picture and settings share a batch.

## Limits

- No rig or animation editor window, Scene-view picking or bone gizmos (D11a). Scripted rig authoring:
  [d11a/rig-editor.md](../d11a/rig-editor.md). Keyframe motions and C# posing:
  [d11a/animation.md](../d11a/animation.md).
- Unlit, straight alpha only: no 2D lights or normal maps.
- Rig pictures are separate files; sprite sheet regions and atlases are not referenced.
- Constraints solve once, in order; one is not re-solved when a later one moves its bones.
- Scaling the first bone of a two-bone chain unevenly at run time (or through a `transform` constraint) makes the
  solution approximate.
- CPU skinning, repeated per camera. No performance measurements.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- `./build.sh --config Debug --jobs 8` passed; the player workspace and the managed API, runtime and build tool
  projects built; `tools/gen_csharp_components.py <catalog> --check` matches.
- `--headless --skeleton2d-test`: `D11 skeleton2d 210 checks RESULT PASS`. Covers format refusals, cooked
  determinism, every changed byte and truncation, loose and mounted-pack loading, known-answer hierarchy, weights, IK
  and constraints, the vertices, UVs and colours the sprite pass builds, skins, draw order, culling, scene round trip
  and reset on play stop.
- Packed export of `tests/fixtures/2d-skeleton` (`Tallow.Build.dll export ... --platform linux --config Debug
  --csharp-runtime jit`; the export step cooked 1 of 1 rigs), then the exported player with
  `--frames 120 --screenshot`: [packed-player.png](packed-player.png). 20 of 20 sampled pixels matched: the IK-posed
  arm, a weighted elbow corner that neither bone alone would cover, badge over torso and arm, arm over torso, hand
  over arm, nothing at the setup arm position, and the wider torso of the second object's skin.
- Unchanged: D1 `--frames 9000` PASS (y=0.4800), `--render2d-test`, `--sprite-asset-test`, `--sprite-atlas-test`,
  `--sprite-reference-test`, `--sprite-editor-test`, `--tilemap-test`, `--tileset-test`, `--tilemap-editor-test`,
  `--image2d-test`, `--animator2d-test`, `--animation2d-editor-test` all PASS.

Not covered here: Windows, macOS, mobile and web, AOT, and a windowed editor session (the editor target compiles and
draws through the same pass).

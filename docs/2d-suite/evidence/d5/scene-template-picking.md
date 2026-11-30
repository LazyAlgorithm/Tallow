# D5b — 2D scene template and Scene-view picking/framing

## What changed

- `Engine/src/Scene/Scene2DTemplate.bf` (new) builds the content of a new 2D scene:
  a pixel-perfect orthographic camera (320x180 at 100 reference pixels per metre, so
  `orthographicSize` 0.9) at `(0, 0, -10)` looking down +Z at the world XY plane, and one
  1x1 sprite with `SpriteRenderer`, `Rigidbody2D` and `Collider2D` on the shared
  GameObject/Transform/component workflow. No new serialized field or scene format.
- The editor can create it from File > **New 2D Scene** (`EditorApp.NewScene(true)`) and
  from the Project panel's New menu > **2D Scene** (asset kind 20). Both save through the
  ordinary `SceneSerializer`, so the result reopens like any scene.
- `PhysicsAuthoring2D.TryWorldShape` (new) is the one prepared description of an authored
  collider — the scaled primitive, its world-plane centre, world Z and planar angle,
  produced by `PhysicsColliderTransform2D.Prepare` exactly as body creation uses it.
  `DrawCollider` now draws through it (same geometry/colours as D5a), and:
  - `PhysicsAuthoring2D.Pick` ray-tests the real box/circle/capsule on the object's XY
    plane, returning the world distance or -1.
  - `PhysicsAuthoring2D.WorldBounds` returns the world box round the prepared primitive,
    for framing.
- `SpriteRenderer2D.Pick` ray-tests the drawn quad in the sprite's own space (tilted and
  offset planes included) and returns the world distance or -1.
- `Editor/src/Panels/SceneView.bf` `PickObject` now also considers every enabled
  `SpriteRenderer` and `Collider2D`, honouring the same active-world, editor-only,
  Show Only and pick-lock/hidden rules as mesh renderers, and keeps the nearest hit. A
  2D-only object with no mesh is selectable, and mixed 2D/3D scenes pick whichever is
  closest.
- `Editor/src/App/EditorScene.bf` `FocusSelected` (F) frames the union of the mesh,
  sprite and prepared-collider world bounds, so a mixed entity frames all of its visible
  and collidable extent. Transform tools and snapping are unchanged: they act on the same
  shared GameObject/Transform.

## Verification

- `BeefBuild -workspace=... -config=Debug -platform=Linux64` — PASS, warnings only.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` — all prior D3a/D3b/D3c/D4/D5a gates PASS and new
  `D5b 2D template/picking/framing RESULT PASS`:
  - template: camera present, orthographic and pixel-perfect at -Z; 1x1 sprite with a
    valid collider, `Rigidbody2D` and `Collider2D`;
  - picking: sprite quad hit/miss and its own Z plane; box, rotated box, circle radius and
    capsule straight-section+radius hit/miss; invalid authoring not pickable;
  - framing: sprite and collider world-bounds centre/extents, including a rotated collider.
  The runner still exits 133 in the pre-existing Debug teardown trap after results print.
- Headless 3D regression: `--headless --frames 9000` — `D1 RESULT PASS y=0.4800` and
  `D3b5 managed-authoring RESULT PASS`, exit 0.

## Remaining D5 work

D5c drag-editable collider handles; D5d polygon/edge-chain collider shapes (provider +
native + bindings); D5e composite collider generation; D5f runtime physics debug
visualization; D5g playable fixture and editor/player comparison.

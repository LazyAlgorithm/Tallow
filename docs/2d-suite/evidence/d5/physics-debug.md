# D5f — 2D physics debug visualization

## Change

- `Engine/src/Physics/PhysicsDebug2D.bf` (new): `PhysicsDebug2D` has two switches,
  `InScene` and `InGame`, both off by default, plus `Categories` (`PhysicsDebugCategory2D`:
  Colliders, BodyAxes, Joints, Contacts; the values are the Rapier2D debug-render bits
  1/2/8/16). `Emit` asks the live `Scene.Physics2D` for the provider's own debug lines
  (`PhysicsWorld2D.DebugLines`), one category at a time, and gives each category its own
  colour: colliders cyan, axes red, joints violet, contacts yellow. Lines lie on the z = 0
  plane in world metres. A scene that is not playing has no planar world, so nothing is
  drawn; the D5a authoring gizmos cover edit mode.
- `PhysicsDebug2D.Frame(scene)` runs once per frame. With `InGame` on, it writes to
  `DebugDraw.Lines`, which the Game view, the Scene view and a player all draw. With only
  `InScene` on, it writes to `Gizmos.Lines`, which only the Scene view draws.
- Editor: View > Physics 2D Debug has the Scene View and Game View switches and a toggle
  for each category. `EditorApp.OnRender` calls `Frame` before it builds gizmos and draws
  the views.
- Player: `GameApp` calls `Frame` before it draws its cameras. `--physics2d-debug` turns
  on `InGame`.
- No serialized field, binding or scene format changed.

## Verification

- BeefBuild Debug Linux64: PASS.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` prints `D5f physics debug lines RESULT PASS`, and all earlier gates
  still PASS (`D3a RESULT PASS`). Exit 133 is the known Debug teardown trap.
  - Gating checks:
    - an edit-mode scene and a null scene draw nothing;
    - a live world with both switches off draws nothing;
    - Scene only writes gizmo lines and no DebugDraw lines;
    - Game writes the same number of lines to DebugDraw and none to gizmos;
    - a category subset draws only that category's colour;
    - no categories draw nothing;
    - a stopped scene draws nothing.
  - Content checks:
    - live colliders, rope joint, resting-box contacts and body axes each appear in
      their own colour;
    - moving the provider body by +20 m moves its collider lines, on z = 0.
- Windowed (Vulkan, 1600x900): `--scene docs/2d-suite/evidence/d5/physics-debug.tscene
  --physics2d-debug --frames 240 --screenshot …` gives
  [physics-debug-on.png](physics-debug-on.png). It shows the anchor box and bob circle
  outlines, both bodies' axes, the rope joint line, and a contact on the settled box. The
  same run without the flag differs from it only at those line pixels: 2709 pixels inside
  (349,113)–(1251,822).
- Baseline `--headless --frames 9000`: `D1 RESULT PASS y=0.4800` and `D3b5 managed-authoring
  RESULT PASS`, exit 0. The fixture `project.tallow` the run rewrote was reverted.

## Notes

- A `Rigidbody2D` without any collider does not get its authored joint (it stays
  `SynchronizationPending`). The test anchor has a small collider for that reason. This is
  existing behaviour and was not changed here.
- Debug lines lie on z = 0, the same plane as the sprites. Where a line falls exactly on a
  sprite's edge, the depth test can partly hide it.

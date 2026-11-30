# D5c — 2D collider editing handles

## What changed

- `Engine/src/Physics/PhysicsAuthoring2D.bf` gains the collider handle model, side-effect
  free so it is testable headlessly:
  - `PhysicsColliderHandle2DKind` (`None`, `Center`, `Corner`, `CircleRim`, `CapsuleCap`,
    `CapsuleSide`) and `PhysicsColliderHandle2D` (a kind and its object-local XY point, in
    the same metres/axes `center`, `halfExtents` and `radius` are authored in).
  - `PhysicsAuthoring2D.Handles` returns the handles for the authored collider: its centre,
    a box's four corners, a circle's rim, or a capsule's two caps and both sides. Invalid
    authoring has none, matching the D5a gizmo rule.
  - `PhysicsAuthoring2D.ApplyHandle` moves one handle to an object-local point and writes
    the value it controls (`center`; both `halfExtents` from a corner; `radius` from a rim
    or capsule side; the capsule's straight `halfExtents.y` from a cap, beyond the radius).
    Each written value snaps to the step when one is given. Sizes clamp to the smallest
    valid value (`0.001` for strictly positive extents/radius, `0` for a capsule's straight
    section), so a drag onto the centre never leaves invalid data behind mid-drag. Invalid
    authoring is never edited. It returns whether the data changed.
- `Editor/src/Tools/Collider2DTools.bf` (new) is the Scene-view interaction:
  - `UpdateCollider2DHandles` (called with the other mouse-owning tools, so the handle wins
    the click and the transform gizmo leaves it alone) hit-tests the handles in screen
    space through the current view-projection (10 px reach), starts a drag on mouse-down,
    and while held intersects the mouse ray with the collider's own XY plane (the
    object's world Z), converts that point to object-local metres through
    `Transform.WorldToLocal`, and applies it. Snapping follows the transform gizmo's
    `SnapActive`/`mSnapMove` (Ctrl inverts it). Each changed frame calls `MarkDirty`, so
    the existing undo machinery records one step when the mouse is let go and nothing when
    a drag snaps back onto its starting value.
  - `BuildCollider2DHandles` draws a six-pixel circle over the scene (`Gizmos.OnTopLines`,
    so sprites never hide it) at each handle, white for the one hovered or dragged, amber
    otherwise, only in edit mode, for an enabled collider, under the same Show Only and
    hidden-object rules as the outline.
- `Editor/src/Panels/SceneView.bf` calls the update before the transform gizmo and the
  drawing with the other built-in gizmos. Selection, transform tools and prefabs are
  untouched: a handle edit changes only `Collider2DData`, the same data the Inspector
  edits.
- No serialized, binding or scene-format change.

## Verification

- `BeefBuild -workspace=... -config=Debug -platform=Linux64` — PASS, warnings only.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` — all prior D3a/D3b/D3c/D4/D5a/D5b gates PASS and new
  `D5c collider handles RESULT PASS`:
  - handle positions: box centre + four corners (offset centre included), circle centre +
    rim, capsule centre + two caps + both sides, no handles for invalid authoring;
  - edits: centre drop and snapped centre; corner re-size, snapped extents, corner dragged
    onto the centre keeps the box valid; circle/ capsule radius from a rim/side; capsule
    cap sets the straight section beyond the radius and flattens to 0 when dragged inside
    it, still valid;
  - only a changed drag writes (a snap back to the same value reports no change), and an
    edit changes the saved scene text, which is the undo baseline.
  The runner still exits 133 in the pre-existing Debug teardown trap after results print.
- Headless 3D regression: `--headless --frames 9000` — `D1 RESULT PASS y=0.4800` and
  `D3b5 managed-authoring RESULT PASS`, exit 0.

## Remaining D5 work

D5d polygon/edge-chain collider shapes (provider + native + bindings); D5e composite
collider generation; D5f runtime physics debug visualization; D5g playable fixture and
editor/player comparison.

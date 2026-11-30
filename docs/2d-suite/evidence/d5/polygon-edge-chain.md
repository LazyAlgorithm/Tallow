# D5d — 2D polygon and edge-chain colliders

## What changed

- Native (`native/tallow_physics2d.{h,cpp}`, in WIP commit 383a9d4d): `tn_physics2d_create_polygon`
  and `tn_physics2d_add_collider_polygon` build shape 3 (Polygon, Rapier2D convex hull) and
  shape 4 (EdgeChain, Rapier2D polyline) from an XY point array (cap 4096), with the same
  pose/settings/collider-settings/local-angle contract as the primitive entrypoints. They
  reject a null world/points, too few points (3 hull, 2 chain), non-finite points, a
  degenerate hull, primitive shape ids and bad body handles, without changing anything.
  The original entrypoints still reject 3/4. Builds without Rapier2D have stubs.
- `PhysicsWorld2D.bf`: `PhysicsShape2D` gains `Polygon` and `EdgeChain`. New
  `PhysicsPoints2D` is a fixed 64-point inline value, so prepared bodies stay plain values
  that the ownership comparisons can use. `PhysicsBodyDesc2D.points`, and the provider
  calls `CreateConfiguredPolygonBody`/`AddPolygonCollider` (Rapier2D backend overrides
  them).
- Authoring (`PhysicsAuthoring2D.bf`):
  - `Collider2DData.points` is a `List<Vector2>` relative to `center`. It is saved, shown
    in the Inspector and owned by the data, and `Collider2D.OnRemove` frees it through
    `HandleComponents.FreeLists`.
  - `Validate` reports `InvalidGeometry` for:
    - a missing point list, or more points than the capacity;
    - non-finite points;
    - a polygon with fewer than 3 points or no hull area;
    - a chain with fewer than 2 points or with repeated neighbouring points.
    The tolerances are relative to the extent of the points.
  - Primitive extents and radius are ignored for point shapes.
- Preparation (`PhysicsColliderTransform2D`, `PhysicsBodyPreparation2D`): point shapes
  accept any XY scale. Points become `(x*sx, y*sy)`, mirrored under reflection, and are
  validated again. Creation and additional colliders go to the polygon provider calls.
  `PhysicsBodyOwnership2D` compares points, so a point edit replaces the body from the
  current authoring.
- Gizmos and editor:
  - The outline is the counter-clockwise convex hull for a polygon (`Hull`, matching
    Rapier's) and the segments for a chain.
  - A polygon picks inside its hull, and a chain within 0.05 m of a segment.
  - Framing bounds enclose the points.
  - Each point has a `Vertex` handle (`PhysicsColliderHandle2D.index`). A drag that would
    make the geometry invalid is refused and leaves the point where it was.
  - `Collider2DTools` follows the handle index.
- Managed: `NativeComponents.Generated.cs` has `PhysicsShape2D.Polygon = 3` and
  `EdgeChain = 4`.

## Verification

- `tests/physics2d/polygon.cpp` (c++ `-Werror`, plus the clang ASan/UBSan variant) —
  `D5d native polygon/edge-chain PASS`:
  - A triangle with an interior point settles in a static V chain at x≈0, y≈0.53.
  - The ray hits it, and the debug lines draw both shapes.
  - A dynamic chain-only body stays finite.
  - A polygon and a chain are added to a box body.
  - Every invalid input is rejected.
- `tests/physics2d/stub.cpp` — the new entrypoints link and fail safely without a provider.
- `BeefBuild -workspace=... -config=Debug -platform=Linux64` — PASS.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` — all prior gates PASS, `D3a RESULT PASS`, and the new
  `D5d polygon colliders RESULT PASS` checks:
  - validation of counts, collinear points, NaN, repeated chain neighbours, capacity and
    unknown shape;
  - prepared points under non-uniform reflected scale (and the centre);
  - automatic scene sync of a chain floor, a polygon body and a child polygon added as a
    second collider; the triangle rests in the V;
  - a live point edit recreates the body;
  - flattened points report `InvalidGeometry` and hold no body;
  - chain points survive save/reload and the reloaded chain synchronizes;
  - the outline hull drops an interior point;
  - polygon and chain picking, and framing bounds;
  - vertex handles, a snapped vertex drag, a refused invalid drag and an out-of-range
    index.

  The runner still exits 133 in the pre-existing Debug teardown trap after the results
  print.
- `TallowLauncher --write-component-catalog` followed by
  `python3 tools/gen_csharp_components.py catalog.tsv`:
  - Regenerated the enum.
  - A rerun with `--check` reports no stale diff.
  - `Tallow.ManagedRuntime` and `Tallow.Build` build with 0 errors.
- Headless 3D regression (`--headless --frames 9000`):
  - `D1 RESULT PASS y=0.4800` and `D3b5 managed-authoring RESULT PASS`, exit 0.
  - The launcher's write to the fixture `project.tallow` engine path was reverted.

## Remaining D5 work

- D5e: composite collider generation.
- D5f: runtime physics debug visualization.
- D5g: playable 2D fixture.

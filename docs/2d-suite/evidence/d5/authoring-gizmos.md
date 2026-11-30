# D5a — 2D authoring visibility (Scene-view gizmos and component menu)

## What changed

- `Collider2D`/`Joint2D` handles in `Engine/src/Physics/PhysicsAuthoring2D.bf` now have a
  `static void DrawGizmos(GameObject, bool)` that the shared `HandleComponents` registry
  discovers, so the Scene view draws them through the same path as the 3D handles.
  - A selected `Collider2D` draws its authored primitive: box edges, a circle, or a
    capsule-Y outline (straight section `halfExtents.y` each way plus a radius arc at each
    end). Geometry is produced by `PhysicsColliderTransform2D.Prepare` — the same world
    pose, scaled dimensions and collider-local angle body creation uses — so object
    rotation, scale, a collider `center` offset, a flipped ancestor and a descendant
    collider all read as the physics shape. Solid colliders are green, triggers amber.
  - A selected `Joint2D` draws its anchor sphere, its local `axis` and a line from its
    anchor to the connected body's `connectedAnchor`.
  - Gizmos draw nothing when unselected or when the authored data fails
    `PhysicsAuthoring2D.Validate`; invalid values stay editable and reported by
    `ValidationError`.
- `Editor/src/Panels/InspectorPanel.bf`: Add Component now files `Rigidbody2D`,
  `Collider2D` and `Joint2D` under Physics (with body/collider icons) and
  `SpriteRenderer` under Rendering, instead of the Scripts fallback.

No serialized field, generated binding or scene-format change.

## Verification

- `BeefBuild -workspace=... -config=Debug -platform=Linux64` — PASS, warnings only.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` — all prior D3a/D3b/D3c gates PASS and new
  `D5 authored-gizmos RESULT PASS` (unselected draws nothing; box edges, centre offset,
  trigger colour, object rotation, circle radius on every vertex, capsule caps/sides,
  invalid authoring; joint anchor sphere/axis/connector, no connector unconnected,
  local anchor offset, invalid joint). The runner still exits 133 in the pre-existing
  Debug teardown trap after all results print.
- `TallowLauncher --write-component-catalog` +
  `python3 tools/gen_csharp_components.py catalog.tsv --check` — no stale binding diff.
- Headless 3D regression: `--headless --frames 9000` — `D1 RESULT PASS y=0.4800`,
  `D3b5 managed-authoring RESULT PASS`, exit 0.

## Remaining D5 work

Split into D5b–D5g in the progress plan: 2D scene template and sprite/collider picking and
framing; drag-editable collider handles; polygon/edge-chain collider shapes (provider +
native + bindings); composite collider generation; runtime physics debug visualization;
and the playable fixture/exported-player comparison gate.

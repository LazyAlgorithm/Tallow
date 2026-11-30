# D5e — 2D composite collider generation

## What changed

- `PhysicsBodyPreparation2D.Members` is now the one composite generation rule. It returns
  the enabled `Collider2D`s on active descendants of a `Rigidbody2D`, in object-id order. A
  nested `Rigidbody2D` ends the descent, so that subtree forms its own body's composite.
  `Gather` (provider preparation) and the editor both read this list, so the outline you
  author is the compound body that gets built.
- Each member stays a separate provider collider on one compound body. It keeps its own
  `membership`, `mask`, `isTrigger`, material and mass (`PrepareCollider`). The ownership
  ledger (`SameCollider`) compares these values, so any member edit, addition, removal,
  enable toggle or reparent replaces the compound automatically.
- `Rigidbody2D.DrawGizmos`: a selected body outlines every member through
  `PhysicsAuthoring2D.DrawComposite`. Each member uses its own green (solid) or amber
  (trigger) colour, and invalid members are not drawn. The body's own collider is still
  drawn by its `Collider2D`.
- `PhysicsAuthoring2D.CompositeBounds` gives the world bounds of the body's own collider
  plus all its members. `EditorScene.FocusSelected` (F) uses it for a selected 2D body.
- No serialized field, binding or scene format changed.

## Verification

- BeefBuild Debug Linux64: PASS.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless
  --physics2d-test` prints `D5e composite colliders RESULT PASS`, and all earlier gates
  still PASS.
  - Authoring checks:
    - member order;
    - nested bodies, disabled colliders and inactive colliders are excluded;
    - a nested body generates its own composite;
    - an unselected body draws nothing;
    - a selected body draws 32 vertices: 4 boxes with 4 edges each, 2 vertices per edge;
    - a trigger member is drawn amber;
    - an invalid member is not drawn;
    - framing bounds enclose the composite and exclude nested bodies.
  - Runtime checks:
    - one provider body holds 4 colliders;
    - a ray with the member's layer mask hits that member, and other masks miss it;
    - a trigger member is hit only by sensor queries;
    - a member's mask lets a layer-2 ball fall through while a layer-1 ball rests at
      y≈0.7;
    - a ball falls through the trigger member and reports a sensor pair;
    - editing a member's mask, membership or trigger flag replaces the compound
      automatically with the new values (new layer queried, now solid, layer 2 now rests);
    - reparenting a member moves it to the other body's composite.
  - The runner still exits 133 in the known Debug teardown trap after the results print.
- Baseline `--headless --frames 9000`: `D1 RESULT PASS y=0.4800` and `D3b5 managed-authoring
  RESULT PASS`, exit 0. The test run wrote the engine path into the fixture
  `project.tallow`; that change was reverted.

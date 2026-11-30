# D3b5 — managed 2D APIs, bindings and conformance gate

2026-11-30, Linux x64 Debug/JIT, `tallow-dev` worktree on `dev`
(`3d77d0bd` plus the D3b5 change). Read the Desktop roadmap item, the D3b4
[pose-coordinator record](pose-coordinator.md) and the authored component and
C# bridge sources before editing.

D3b5 is the D3b split's group 5: expose the authored planar surface to C#,
regenerate bindings before the Player build, and pass the full host conformance
plus automatic-simulation persistence and the CCD limit record. It does not
repeat the D3b1–D3b4 provider, authoring, synchronization, pose-coordinator or
listener work.

## Changes

- `Engine/src/Scripting/CSharpPhysics2DApi.bf`: six `[CSharpExpose]` read-only
  diagnostics resolving the live entity to its authored `Rigidbody2D`,
  `Collider2D` or `Joint2D` and returning that handle's `ValidationError` or
  `SimulationStatus`. `-1` means the object has no component of that kind. No
  provider handle, body id or native pointer crosses the boundary.
- `Managed/Tallow.API/Physics2DComponents.cs`: the managed
  `PhysicsAuthoringError2D` enum and the `ValidationError`/`SimulationStatus`
  properties on the three generated handle partials.
- `Managed/Tallow.API/NativeComponents.Generated.cs`: regenerated, not hand
  edited, with the `Rigidbody2D`, `Collider2D` and `Joint2D` handles and the
  `PhysicsMotion`, `PhysicsShape2D`, `PhysicsJointKind2D` and
  `PhysicsMaterialCombine` enums.
- `tests/fixtures/2d-suite-baseline/src/Scripts/BaselineProbe.cs`: a C# probe
  adds, edits and reads back all three handles, checks the valid, invalid (NaN
  mass) and pending-synchronization diagnostics, then destroys its object.
- `Engine/src/Physics/PhysicsBodyOwnership2DTest.bf`: new
  `D3b automatic-persistence` gate. It authors a floor and a dynamic body,
  starts play, confirms both bodies are created automatically and the actor
  settles, saves the scene while the simulation is live, stops play, reloads
  the document, and confirms the reloaded scene recreates both provider bodies
  on its first fixed tick at the saved simulated pose. The saved document keeps
  the authored components and excludes runtime ownership state.

## Commands and results

Final commands returned the stated results; raw output is beside this file.

| Command (worktree root) | Result |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | PASS; generated 752 bindings at ABI `c7dec392de726ff6` (six new 2D diagnostics) and regenerated the tracked component manifest ([build](managed-authoring/engine-build.txt)) |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | PASS ([exporter build](managed-authoring/exporter-build.txt)) |
| Engine SDK `Tallow.Build.dll --project tests/fixtures/2d-suite-baseline --engine-root .` | PASS; gameplay assembly rebuilt against the regenerated bindings ([gameplay build](managed-authoring/gameplay-build.txt)) |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | 83 `RESULT PASS`, 0 `FAIL`, including `D3b automatic-persistence` and every prior D3b/D3a gate ([host conformance](managed-authoring/scene-test.txt)); the pre-existing Debug static-teardown trap exits 133 after all PASS output |
| Same launcher/project `--headless --frames 9000` | `D3b5 managed-authoring RESULT PASS`; unchanged D1 baseline PASS at y=0.4800 with contact/enter/exit/ray/hierarchy and Start once ([baseline](managed-authoring/baseline-headless.txt)) |

## Coverage

The host gate set exercised by this run includes the authored features and
both-body conformance the item names: body, collider and joint authoring and
live edits; automatic body/joint creation and replacement; same-GameObject
teleport, parenting and off-plane pose preservation (`pose-coordinator planar`,
`teleport`); owner transitions and action authority; planar and 3D follower
joints and contacts; debug line extraction; typed error and recovery
diagnostics; and the automatic-simulation persistence gate above. The item's
CCD limit is unchanged from the D3b provider record: the continuous flag and a
fast body stopping at a thin wall are asserted by `D3b live-continuous`, and
this provider pin's speculative contacts stop the "discrete" comparison too, so
no discrete-tunneling contrast is claimed.

## Limits

- Linux x64 Debug/JIT only. The full supported build/export/runtime matrix
  remains D13a; no Windows/macOS/web/mobile, AOT, combined Rapier3D archive,
  networking or determinism claim.
- The managed surface is the typed authored-component handles plus read-only
  diagnostics. Gameplay actions and queries (velocity, force/impulse,
  ray/overlap casts) have no C# methods yet; `Physics2D.SetVelocity`/`Push` and
  the provider queries remain engine-facing seams, and `Rigidbody2D` still
  exposes no actions, as the D3b4 record states. This item's check is "managed
  APIs usable from C#", which the probe demonstrates for the authored surface.
- D3c 2D contact/trigger callback dispatch stays separate; it consumes the
  already ordered `Contacts2D`.
- The fixture still starts from the 3D baseline scene; the managed probe runs
  at `Start` and destroys its object, so D1's results are unchanged.

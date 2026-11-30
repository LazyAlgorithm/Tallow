# D3b checkpoint: automatic authored joint synchronization

Verified portion, 2026-11-29. **D3b remains open.** Resumed the clean registered
worktree at `e0055243` and read the generated context, `ARCHITECTURE.md`,
[joint live controls](joint-live-controls.md) and
[source changes](source-changes.md). No other item started.

## Change and boundary

The scene now consumes authored planar joints automatically. A joint is eligible
when an enabled `Joint2D` on an active, non-destroyed object in this scene has both
endpoints resolved to registered body assignments (owned or borrowed) and the
entity is not already in the ownership ledger. `Scene.OwnedJoints2D.Synchronize`
runs after pending Starts in `Tick.Starts` and `Frame.Starts`, and again in
`Tick.Physics` before planar solve. Creation uses fresh endpoint, motion and
geometry resolution in deterministic `GameObject.Id` order, so provider joint ids
do not depend on Flecs chunk order.

The pre-solve pass keeps the existing teardown order: the joint sweep retires
invalid/stale links first, then body synchronization releases or replaces endpoint
bodies, then `CreateMissing` consumes the current body assignments. A body replaced
by authored geometry therefore gets a fresh joint in the same pass. Every sweep
re-resolves construction fields, prepared body-local anchors/axes and complete
endpoint assignments; consumed edits retire through the existing release/retry
path and the same synchronization pass recreates from current authoring. Retained
hinge/slider limits and motors still update in place without retiring the joint.

Invalid authoring and temporarily ineligible endpoints stay editable and never
block the solve: invalid settings, non-planar frames, missing/disabled endpoints,
same-endpoint and dynamic-free pairs are skipped for that pass and diagnosed
through `Joint2D.ValidationError`/`SimulationStatus`. `Joint2D.SimulationStatus`
reports `Synchronized` while the entity holds a live `PhysicsOwnedJoint2D`,
`SynchronizationPending` when valid but not yet consumed, and the existing
validation error otherwise. Provider creation or release failures retain
ownership where applicable and withhold planar solving and contact capture for
that tick, retrying from current authoring.

No owner/follower selection, shared pose writer, serialized schema, managed API or
D3c dispatch changes were added. The 3D world continues to step separately while
planar recovery is pending; the shared freeze and pose coordinator remain D3b4.

## Verification

Linux x64 Debug/JIT only. Raw evidence:
[automatic-joint-sync/](automatic-joint-sync/). The new `D3b joint-automatic` gate
covers joints appearing after Starts with no manual calls, `Synchronized`
diagnostics, complete endpoint assignments, a rope constraint holding a dynamic
endpoint under gravity, construction and endpoint-body replacement in one pass,
invalid authoring retiring without blocking the solve and recovering when
corrected, enable/disable and endpoint disable/restore recreation, a static pair
staying pending, endpoint destruction, and provider creation failure withholding
exactly the retried tick. Existing lifecycle/recovery/motion/geometry/live-control
gates were updated for automatic recreation, as was the connected-joint segment of
the body-geometry gate. Host conformance is 70 `RESULT PASS` and 0 `FAIL`; the
recorded runner exits 139 (133 in earlier runs) from the pre-existing Debug
static-teardown trap after all PASS output. The unchanged 3D fixture still reports `D1 RESULT PASS y=0.4800`
with contact/trigger/ray/hierarchy/Start-once/Destroy.

| Command from the worktree root | Result/evidence |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](automatic-joint-sync/engine-build.txt) PASS; 739 bindings, unchanged ABI `4600cc108391b7e5` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](automatic-joint-sync/scene-test.txt) 70 RESULT PASS, 0 FAIL, including the new automatic-joint gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](automatic-joint-sync/baseline-headless.txt) PASS, unchanged y=0.4800 and lifecycle counters |

Not verified: interactive editor/Inspector play, managed authoring, packed export
of the new behavior, NativeAOT, replay/networking, non-Linux targets, owner/
follower selection and complete mixed-owner conformance. Full supported matrix
stays D13a.

## Exact remaining work

Continue [body geometry](body-geometry.md#exact-remaining-work) with automatic
joint creation/replacement now installed. Do not repeat verified explicit or
automatic body/joint creation, ledgers, release/retirement, live settings,
retained joint controls, geometry replacement or whole-world persistence work.

1. Finish the remaining source-changes items (see
   [source changes](source-changes.md#exact-remaining-work)).
2. Persist `Transform.physicsPoseOwner` and install the guarded
   capture/prepare/solve/readback/follower-refresh/single-commit coordinator,
   including effective owner/follower selection, joint pose/settings authority,
   the shared freeze/recovery policy and late edits.
3. Add managed APIs/bindings, full authored-feature and both-body conformance
   (teleport/parent/off-plane/owner-transition/follower-joint/debug/error),
   automatic simulation project persistence, CCD limits and the full supported
   build matrix at D13a. D3c stays separate.

D3b remains unchecked with identical checklist wording. Local commit ID is in the
Desktop roadmap. No other checklist item started.

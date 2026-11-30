# D3b checkpoint: automatic authored body synchronization

Verified portion, 2026-11-29. **D3b remains open.** Resumed the clean registered
worktree at `06758d9f422cffd8888b0623b3aeddeda963f4e7` and read the generated
context, `ARCHITECTURE.md`, [joint live controls](joint-live-controls.md) and
[source changes](source-changes.md). No other item started.

## Change and boundary

The scene now consumes authored planar bodies automatically. `Scene.OwnedBodies2D.Synchronize`
runs after pending Starts in both `Tick.Starts` and `Frame.Starts`, and again in
`Tick.Physics` before planar solve. Each pass first applies the existing cleanup
and live-settings sweep, then creates or replaces every eligible authored body:
an active, non-destroyed object in this scene with enabled `Rigidbody2D` and
`Collider2D` that is neither borrowed (`PhysicsBodyBinding2D`) nor already owned
(`PhysicsOwnedBody2D`). Candidates are prepared from current authoring and
consumed in deterministic `GameObject.Id` order, so provider body ids do not
depend on Flecs chunk order. Saved `bodyType` is the effective motion until the
pose coordinator owns shared authority; no user/knowledge change is claimed for
owner/follower selection.

Authored geometry edits are no longer terminal. The pre-solve sweep retires an
assignment whose consumed primitive geometry changed, and the same synchronization
pass immediately creates a replacement from the new authoring. Runtime marker or
native-body removal likewise re-creates the body while the components remain
eligible. Disabling, removing or destroying the components/object still retires
without replacement, and invalid authoring (including a temporarily non-planar
frame) is retained for editing and skipped rather than clamped. Automatic passes
do not write the shared Transform, authored data, or 3D bodies.

`Rigidbody2D.SimulationStatus` and `Collider2D.SimulationStatus` now report
`Synchronized` while the entity has a live owned body, `SynchronizationPending`
when valid but not yet consumed, and the existing validation error otherwise.
Joint handles stay `SynchronizationPending`; automatic joint synchronization is
D3b3.

Creation/rollback/recovery failures and release failures still withhold the planar
step and contact capture for that tick while retaining ownership for retry. The 3D
world continues to step independently; the shared freeze and pose coordinator
remain D3b4. Compound/per-collider identity, material and mass remain pending
(no provider API for adding a collider to an existing planar body). Managed APIs
remain D3b5. Prior explicit creation/release, borrowed identity, ordered endpoint
release and retained hinge/slider controls are unchanged.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [automatic-body-sync/](automatic-body-sync/).
The new `D3b body-automatic` gate covers bodies appearing after Starts with no
manual calls, `Synchronized` diagnostics, registered scoped assignments, saved
Dynamic falling onto an authored Static floor, a Static body staying put, live
authored sensor edits and reversals reaching the retained body, automatic
geometry replacement with a rebuilt assignment visible to queries while the old
body is gone, invalid authoring remaining editable and non-blocking followed by
automatic recovery, and removal before the first capture producing no phantom
pair/transition history. Existing ownership/geometry/recovery gates were updated
for automatic replacement (the historical contact assignment is still retained)
and continue to cover withholding and retry. Host conformance is 67 `RESULT PASS`
and 0 `FAIL`; the recorded runner exits 133 from the pre-existing Debug
static-teardown trap after all PASS output. The unchanged 3D fixture still reports
`D1 RESULT PASS y=0.4800` with contact/trigger/ray/hierarchy/Start-once/Destroy.

| Command from the worktree root | Result/evidence |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](automatic-body-sync/engine-build.txt) PASS; 739 bindings, unchanged ABI `4600cc108391b7e5` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](automatic-body-sync/scene-test.txt) 67 RESULT PASS, 0 FAIL, including new automatic gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](automatic-body-sync/baseline-headless.txt) PASS, unchanged y=0.4800 and lifecycle counters |

Not verified: interactive editor/Inspector play, managed authoring, packed export
of the new behavior, NativeAOT, replay/networking, non-Linux targets, compound
colliders and complete mixed-owner conformance. Full supported matrix stays D13a.

## Exact remaining work

Continue [body geometry](body-geometry.md#exact-remaining-work) with automatic
creation/replacement now installed. Do not repeat verified explicit or automatic
body creation, ledgers, release/retirement, live settings, contact history or
whole-world persistence work.

1. Finish the remaining source-changes items (actual asset completion, global
   orphan handling, revision activation and ordered migrations are already
   recorded there; see [source changes](source-changes.md#exact-remaining-work)).
2. Add compound/per-collider planar bodies: provider support for adding colliders
   to one body, per-collider identity/material/mass, and their authored data,
   automatic replacement and diagnostics.
3. Consume `OwnedJoints2D` automatically with fresh resolution, body pose/settings
   synchronization, construction/geometry replacement and per-component
   diagnostics. Live hinge/slider controls exist only for explicitly created
   owned joints.
4. Persist `Transform.physicsPoseOwner` and install the guarded
   capture/prepare/solve/readback/follower-refresh/single-commit coordinator,
   including the shared freeze/recovery policy for failed planar cleanup.
5. Add managed APIs/bindings and full both-body conformance; persistence of
   automatic simulation and the full build matrix remain later gates.

D3b remains unchecked with identical checklist wording. No other checklist item
started.

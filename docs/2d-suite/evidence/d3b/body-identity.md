# D3b checkpoint: planar bodies resolve to scene entities

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `6707fa30bc4b166deeed24fd05b9f12f0d4eceda` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [facade motion](facade-motion.md) and [persistence prerequisites](source-changes.md).
Reviewed-baseline ancestry verified; source/compiler/provider worktrees intact.

## Change and boundary

`Scene.Bodies2D` maps borrowed planar provider bodies to runtime
`PhysicsBodyBinding2D` data on the GameObject's existing Flecs entity. This can
sit beside RigidbodyData and any other 3D/shared components. Bind requires a
live object in this scene and a live body in its planar world; duplicate body
or object assignments, invalid inputs and deferred structural changes return
typed errors. Repeated identical binds are idempotent. Unbind requires both the
entity and exact scoped body reference, leaving provider bodies alive. Query
hits can resolve their current world-local IDs through the registry; retained
references carry a process-local generation that differs across scenes and is
retired on Stop/Clear. Resolution checks both registry and ECS data, entity
liveness, ObjectLink and provider membership before returning a GameObject.
Destroyed objects are rejected without dereferencing freed object pointers.

Contact pair/transition data now includes canonical endpoint entity generations.
Enter/Stay capture current bindings; Exit preserves the prior pair's captured
identities even after both body and object disappear. Consumers must test entity
liveness before access. Unbound endpoints remain null. The fixed-step path prunes
stale bindings after contact capture; Stop/Clear remove bindings before retiring
the provider. These runtime types have no authoring attribute and are excluded
from scene data. No document revision or managed ABI change is needed.

This is an internal identity integration, **not authored body synchronization**.
Callers still own body creation/destruction, binding and activation. Destroying a
GameObject does not destroy a borrowed planar body; the pending authored state
must do so. Bindings allow one planar body per GameObject, consistent with one
Rigidbody2D; compound/per-collider identity is unfinished. There are no tombstones
for an Enter/Exit that occurs entirely before the first contact capture after its
binding/body has already been removed: such endpoints remain null. Previously
captured pairs retain their identities on Exit. D3c dispatch is not implemented.
Scene still solves worlds separately, and this registry never writes Transform
or changes either body's motion/authority. No persistence migration, authored
component fields, native/provider code or managed API was added.

## Verification

Linux x64 Debug/JIT. Logs: [body-identity/](body-identity/).

Host and packed fixtures cover actual Rigidbody + BoxCollider and a bound planar
body on the same GameObject/entity, no pose write during binding, live planar ray
lookup, two independent scenes, typed validation/error atomicity, deferred
refusal, idempotence, explicit replacement, borrowed native lifetime, ECS removal,
object destruction/replacement, contact canonicalization, Enter/Stay,
unbound/rebound endpoint snapshots, historical removal Exit, and Stop/restart/
Clear with serialization exclusion. Both real physics worlds coexist; this does
not claim coordinated both-body solver/pose or authored persistence conformance.
The selected provider allocates globally increasing IDs. Foreign/retired scope
checks explicitly substitute a currently bound ID under an obsolete scope; no
actual provider ID reuse is claimed.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended worktree/branch, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](body-identity/engine-build.txt) PASS; 731 regenerated bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](body-identity/scene-test.txt) PASS, body-identity and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](body-identity/baseline-headless.txt) PASS, y=0.4800/Ground/trigger/ray/hierarchy/Start once/Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](body-identity/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](body-identity/exporter-build.txt) PASS; [SDK command](body-identity/exporter-command.txt), tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](body-identity/export-packed.txt) PASS; [exact command](body-identity/export-command.txt), [output](body-identity/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](body-identity/packed-scene-test.txt), [baseline](body-identity/packed-baseline.txt) PASS |
| Corresponding prior gates, baseline/source preservation, ancestry, whitespace and roadmap invariants | [Verification](body-identity/verification.txt) PASS |

Initial compilation found a short-circuit output declaration
([initial log](body-identity/engine-build-initial.txt)); split guards. Test
compilation found the same output scope issue in a compound assertion
([test log](body-identity/engine-build-tests.txt)); predeclared the output.
The [first runtime](body-identity/scene-test-initial.txt) failed two test-only
assumptions that provider IDs restart at one; inspected the global atomic native
allocator and corrected tests to exercise scope mismatches with current IDs.
The [first successful build](body-identity/engine-build-first-pass.txt) preceded
those assertion corrections; final build and all final runtime gates pass.
Existing warnings and expected refusal diagnostics remain. Native/sanitizer
suites not repeated (native unchanged). Actual Rapier3D gates SKIP (archive not
linked). Interactive editor, new loose export, NativeAOT, authored planar
persistence, networking/replay and non-Linux execution remain unverified.
Full supported build/runtime matrix stays at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, rollback/crash recovery/cleanup, emptied-cell
   deletion/restoration/termination/external-writer races, real asset completion,
   immediate preview invalidation/offline reassignment/global orphan handling,
   revision activation/transactional metadata/selected-engine gates/idempotent
   migrations. Do not repeat verified streaming fixes.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers, material assets/joints and full
   scene/prefab/project persistence. Reuse Bodies2D for binding live owned bodies;
   ensure destruction/disable removes owned provider bodies and exact bindings.
   Compound/per-collider identity/materials/mass remain. Removal-before-first-
   capture identity history is not supplied by this registry. Wire live controls,
   point actions and full geometry preparation/local angle into synchronization
   with disable/diagnostic/recovery and public fixed-joint frame degree conversion.
3. Persist shared Transform ownership; install guarded Scene capture/prepare/
   solve/readback/follower-refresh/single-commit coordination, parent validation,
   freeze/recovery/late edits and follower listener/material/recontact/waking/
   recovery/action authority. Use facade SetStepMotion between steps and exact
   shared commit acknowledgement after successful follower refresh before
   CompleteStep(false). Invalidate history on real transitions. Capture Contacts2D
   after the final refresh, then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains. TransformData lacks owner policy and Scene
   still solves worlds separately.
4. Managed components/queries (including all-hit rays)/degree conversion and
   regenerated bindings; complete authored-feature/same-GameObject both-body
   teleport/parent/off-plane/owner-transition/follower-joint conformance,
   dimension-local contacts/queries, debug draw, teardown/errors and provider CCD
   limits. D3c callbacks remain separate.

Do not repeat verified body identity/endpoint snapshots, facade motion/commit
acknowledgement, ray-all/fixed/reflected frames, geometry/pose adapters, live
controls, point actions or streaming fixes. Full binding generation precedes
Player compilation. Checklist unchanged and unchecked; no other item started.
Local commit ID is recorded in the Desktop roadmap.

# D3b checkpoint: contact lifetimes follow body assignments

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `3c96597f59b9a4397c77829bf632dfce729c980e`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [binding generations](binding-generation.md) and
[persistence prerequisites](source-changes.md). Reviewed-pin ancestry passed.

## Change and boundary

A touching native pair previously refreshed its entity snapshot and emitted Stay
when its body was unbound or reassigned. A new assignment could inherit the old
assignment's contact lifetime; same-body/same-entity reassignment was invisible.

Contact endpoint snapshots now retain complete PhysicsBodyReference2D values
(world, assignment generation and body) beside entity generations. The registry
provides a current snapshot only when all existing liveness/generation checks
pass, clearing both outputs on failure. Reconciliation compares assignments for
still-touching endpoints. A change emits Exit with the old snapshot, followed by
Enter with the current snapshot. Unbound endpoints carry null/zero identity;
binding or unbinding also starts a fresh contact lifetime. Idempotent Bind emits
ordinary Stay. The synthetic assignment Exit does not claim native removal;
endpoint geometry remains the current native pair geometry. Ordered provider
stops/restarts still run before endpoint reconciliation. Historical Exit retains
its old reference even after the entity or body disappears.

This changes internal transient ECS data only, without authored schema, native
provider or public managed API changes. It does not dispatch gameplay callbacks
(D3c), own bodies, install activation/pose authority or preserve assignment
history for bodies removed before their first contact capture. Assignment
changes entirely between captures without an observed binding are not replayed.
Scene still solves worlds separately. Full D3b exit criteria remain unmet.

## Verification

Linux x64 Debug/JIT. Raw evidence: [contact-assignments/](contact-assignments/).

Actual provider/Scene tests cover unbind while touching, rebind after a captured
unbound endpoint, same-body/same-entity unbind/rebind between captures, reassignment
to a different entity, complete snapshot outputs, failure output clearing,
idempotent Stay, ordered Exit/Enter sequences, historical reference retention,
endpoint geometry/removal provenance and subsequent native/object teardown.
Existing host/packed identity, generation, contact, persistence and mixed-world
gates remain passing. Runtime identities remain excluded from scene saves.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended branch, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](contact-assignments/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](contact-assignments/scene-test.txt) PASS, new contact-assignments and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](contact-assignments/baseline-headless.txt) PASS, y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](contact-assignments/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-assignments/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](contact-assignments/export-packed.txt) PASS; [exact command](contact-assignments/export-command.txt), [output](contact-assignments/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](contact-assignments/packed-scene-test.txt) and [baseline](contact-assignments/packed-baseline.txt) PASS |
| Gate comparison, baseline/source preservation, ancestry, whitespace and roadmap invariants | [Verification](contact-assignments/verification.txt) PASS |

No compiler/runtime fixes were required. Existing unrelated compiler warnings
and expected refusal diagnostics remain. Native/sanitizer suites not repeated
(native unchanged). Actual Rapier3D gates SKIP (archive not linked). Interactive
editor, new loose export, NativeAOT, authored planar persistence, networking/replay
and non-Linux execution remain unverified. Full supported matrix stays D13a.

## Exact remaining work

Resume [binding-generation.md](binding-generation.md#exact-remaining-work),
[body-identity.md](body-identity.md#exact-remaining-work) and
[source-changes.md](source-changes.md#exact-remaining-work):

1. Whole-world immutable preparation/staging/publication, rollback, crash recovery,
   cleanup, emptied-cell deletion/restoration and external-writer races; actual
   asset completion, immediate preview invalidation, offline reassignment/global
   orphan handling; revision activation, transactional metadata, selected-engine
   compatibility and ordered/idempotent migrations.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers, materials and scene/prefab/project
   persistence. Owned teardown must retain the full Bind reference. Compound/
   per-collider identity/materials/mass and removal-before-first-capture identity
   history remain. Wire live controls/actions and full geometry/local angle into
   synchronization with diagnostics/recovery. Use the assignment snapshots here
   for retained contact identity; do not reconstruct references from entity/body.
3. Persist Transform owner; install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting, freeze/recovery, late
   edits and follower listener/material/recontact/waking/action authority. Use
   facade SetStepMotion/history invalidation/exact commit acknowledgement;
   capture Contacts2D after final refresh then prune Bodies2D. Rapier3D support
   or explicit mixed-owner rejection remains.
4. Managed components/queries/degree conversion, regenerated bindings and full
   authored-feature/both-body teleport/parent/off-plane/owner-transition/follower-
   joint host/player conformance, dimension-local contacts/queries, debug draw,
   teardown/errors and provider CCD limits. D3c dispatch remains separate.

Do not repeat verified contact assignment boundaries, reference generations,
runtime identity/facade seams, query/geometry/frame adapters, live controls/actions
or streaming fixes. Full generation precedes Player compilation. Checklist stays
identical and unchecked; no other item started. Commit ID is in the roadmap.

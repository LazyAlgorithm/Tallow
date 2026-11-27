# D3b checkpoint: retire references after planar body reassignment

Verified portion, 2026-11-27. **D3b remains open.** Resumed the clean registered
`feature/2d-suite` worktree at `195c480eba461399c27d653ba90e541e28173f86`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [body identity checkpoint](body-identity.md) and
[persistence prerequisites](source-changes.md). Reviewed-pin ancestry passed.

## Change and boundary

A retained PhysicsBodyReference2D previously contained only world scope and body
ID. Unbind followed by rebinding the same body in the same run made the old
reference usable again. In particular, delayed teardown with the original entity
could unbind a later assignment to that same entity.

References now include a monotonically increasing assignment generation within
the registry. Idempotent Bind returns the existing generation; successful new
assignments advance it. The registry keeps the expected generation independently
of ECS bytes. Scoped lookup and exact Unbind check it, and all live resolution
also checks that ECS data matches the registered generation. Restoring stale ECS
bytes cannot revive old references. Prune/Clear remove matching bindings as
before; Prune leaves externally replaced, mismatching ECS bytes untouched, so
their owner must remove/repair them before rebinding. Neither operation destroys
borrowed provider bodies. Unscoped body-ID lookup remains a current-query API;
callers retaining identity must use the full reference returned by Bind.

This changes internal transient data only. No authored component, serialized
schema, native provider or public managed API changed. Contact endpoint snapshots
still contain entity generations, not assignment references; pre-first-capture
removal history remains absent. Scene still solves worlds separately. This does
not implement body ownership, activation or shared pose coordination.

## Verification

Linux x64 Debug/JIT. Evidence: [binding-generation/](binding-generation/).

New host and packed-player assertions cover nonzero generations, same-body/same-
object rebinding, stale lookup with null output, stale GameObject lookup and exact
teardown rejection, idempotence, missing generation, same-body reassignment to a
different object, stale ECS replacement, Prune/repair/rebind and scope retirement
through Clear. Existing identity/contact teardown and both-world fixtures pass.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended branch, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](binding-generation/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](binding-generation/scene-test.txt) PASS, binding-generation/body-identity and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](binding-generation/baseline-headless.txt) PASS, y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](binding-generation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](binding-generation/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](binding-generation/export-packed.txt) PASS; [exact command](binding-generation/export-command.txt), [output](binding-generation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](binding-generation/packed-scene-test.txt), [baseline](binding-generation/packed-baseline.txt) PASS |
| Explicit gate comparison, baseline/source preservation, ancestry, whitespace and roadmap invariants | [Verification](binding-generation/verification.txt) PASS |

The [initial build](binding-generation/engine-build-initial.txt) found a Beef
short-circuit output-variable initialization diagnostic; split the scope guard
and reran successfully. Existing unrelated compiler warnings and expected refusal
diagnostics remain. Native/sanitizer suites not repeated because native code did
not change. Actual Rapier3D gates SKIP (archive not linked). Interactive editor,
new loose export, NativeAOT, authored planar persistence, networking/replay and
non-Linux execution remain unverified. Full supported matrix stays at D13a.

## Exact remaining work

Resume [body-identity.md](body-identity.md#exact-remaining-work) and
[source-changes.md](source-changes.md#exact-remaining-work), with these requirements:

1. Whole-world immutable preparation/staging/publication, rollback, crash recovery,
   cleanup, emptied-cell deletion/restoration and external-writer races; actual
   asset completion, immediate preview invalidation, offline reassignment/global
   orphan handling; revision activation, transactional metadata, selected-engine
   compatibility and ordered/idempotent migrations.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers, materials and scene/prefab/project
   persistence. Owned body teardown must retain the complete reference returned
   by Bind, including assignment generation; do not reconstruct it from world
   and body IDs. Binding retirement is verified here; authored ownership remains
   absent. Compound/per-collider identity/materials/mass and removal-before-first-
   capture contact history remain. Wire live controls/actions and full geometry
   preparation/local angle into synchronization with diagnostics and recovery.
3. Persist Transform owner policy; install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parent validation, freeze/recovery,
   late edits, follower listener/material/recontact/waking/action authority. Use
   facade SetStepMotion/history invalidation and exact commit acknowledgement;
   capture Contacts2D after final refresh, then prune Bodies2D. Rapier3D support
   or explicit mixed-owner rejection remains.
4. Managed components/queries/degree conversion and regenerated bindings; authored
   feature and same-GameObject both-body teleport/parent/off-plane/owner-transition/
   follower-joint host/player conformance, dimension-local contacts/queries,
   debug draw/teardown/errors and provider CCD limits. D3c callbacks stay separate.

Do not repeat verified assignment generations, runtime identity/contact snapshots,
facade seams, query/geometry/frame adapters, live controls/actions or streaming
fixes. Complete binding generation before Player compilation. Checklist unchanged
and unchecked; no other item started. Local commit ID is in the Desktop roadmap.

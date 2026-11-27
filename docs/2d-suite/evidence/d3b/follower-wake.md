# D3b checkpoint: follower contact activation

Verified portion, 2026-11-27. **D3b remains open.** Resumes the
[native rigid membership checkpoint](native-rigid-membership.md) at local
commit `780d471d24a1c5baec14e91e5cab71cce37d24f3` on the clean registered
`feature/2d-suite` worktree. Reviewed baseline ancestry
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` passed. Read the Desktop roadmap,
source AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract before edits.
No setup was needed; source/compiler/Rapier worktrees remain intact.

## Implemented scope

The read-only geometric probe and cache invalidation intentionally do not wake
sleepers. When a follower leaves a sleeping body's support, the solver can
otherwise keep that body suspended indefinitely. Entering overlap can likewise
leave a sleeper unavailable for collision response.

`PhysicsBackendWorld.WakeContactPeers` now takes **both** pre-movement and
post-movement endpoint snapshots involving changed followers. It collects,
deduplicates and sorts the union of nonsensor body IDs, then submits one batch
for activation. Old endpoints matter even when the new snapshot is empty.
Sensors do not exert support; sensor-only snapshots produce an empty batch.
Only call for followers whose poses changed, after all reads succeed, retaining
body membership through activation. Supplying the entire world's contacts on
every tick would defeat sleeping and violates this helper's intended scope.

The optional `WakeRigidBodies` contract returns -1 for unsupported providers or
invalid/stale/removed/soft bodies. Jolt implements it through
`tn_physics_wake_rigid_bodies`, including native-created rigid bodies. It
preflights the entire batch before mutation, rejects stale generations, sorts
and deduplicates sleeping dynamic IDs, then activates them. Static, kinematic
and already-active bodies remain unchanged. In particular, already-active
sleep timers are **not** reset, unlike repeated calls to Jolt ActivateBody.
The result counts actual sleeping dynamics awakened; duplicate IDs count once.
Empty supported batches return zero. Main thread between solves, with structural
mutation excluded throughout, is required. Numeric body IDs remain world-local.

Activation changes activity and initializes the normal sleep bookkeeping. It
does not integrate, apply impulses, change pose/velocity, invalidate contact
caches, consume ordered events or invoke contact listeners. Normal body
activation notifications are allowed. The endpoint probe remains read-only;
cache invalidation stays a separate explicit operation after follower changes.
Geometry-based activation is conservative: listener-rejected geometric pairs
can wake. Listener validation and material overrides still need a contact
publication policy. Unsupported providers explicitly reject the operation.

This installs no Scene coordinator or gameplay dispatch. It adds no authored
ECS bodies/colliders/joints, Transform owner fields/writes, persistence/schema
or public managed API. Full generation still emits 731 bindings at ABI
`7d53a43cda9c2060`, with no tracked generated API changes.

## Verification

Linux x64 Debug/JIT only. Commands run at the suite root unless specified.
Raw-log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -4 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration, branch and ancestry verified |
| `python3 tools/test_physics_contact_probe.py` | [GCC warnings-as-errors](follower-wake/native-test.txt) PASS |
| Same with `--sanitize` | [Clang ASan/UBSan/leak detection](follower-wake/native-sanitize.txt) PASS; Jolt/JoltC archives uninstrumented |
| C11 include through stdin with `cc -std=c11 -Wall -Wextra -Werror -Inative -Ithird_party/joltc/include -x c -fsyntax-only -`; 64-byte ABI static assertion | [Header/ABI](follower-wake/c-header.txt) PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial compile diagnostics](follower-wake/engine-build.txt); [final full build and binding generation](follower-wake/engine-build-final.txt) PASS |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](follower-wake/scene-test.txt) PASS: new follower-wake gate and all prior D3b/D3a gates |
| Same launcher/project, `--headless --frames 9000` | [Unchanged D1 baseline](follower-wake/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](follower-wake/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](follower-wake/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](follower-wake/export-packed.txt) PASS; [exact destination](follower-wake/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](follower-wake/packed-scene-test.txt) PASS |
| In export, `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](follower-wake/packed-baseline.txt) PASS |

Native tests cover duplicate/mixed-motion batches, exact saved-state preservation
on invalid input and repeated no-ops, elapsed active sleep timers (included by
pinned MotionProperties::SaveState), no contact listener calls, pose/velocity
preservation, empty batches, null/negative input, removed/readded/destroyed/reused
IDs, soft-body rejection and independent worlds with aliasing IDs. Native tests
create all bodies directly, without facade tracking. Existing probe geometry,
filters, rigid membership and no-mutation checks pass too.

Host tests put a dynamic sphere on a kinematic support for 240 ticks and confirm
real sleep. Moving support away leaves the sphere asleep; activation from the
**old** contact snapshot wakes it without moving it or altering velocity/event
count. Cache invalidation and subsequent ordinary fixed steps make it fall.
New overlaps wake too; sensor-only and physically excluded contacts do not.
Duplicate old/new endpoints are idempotent, a late invalid ID leaves a valid
sleeper untouched, stale previous membership fails, and Clear/reuse works.

The first engine compile caught a test variable named Beef's reserved `box`
and fixed-array `.Ptr` access. One targeted correction renamed it and used
`&before[0]`; the final full build and runtime gates passed. No runtime fixes
were needed. Expected Missing2D diagnostics and pre-existing build warnings
remain. Rapier3D runtime gates explicitly SKIP because its archive is absent.

## Exact remaining work

1. Finish contact publication semantics before installing the geometric reducer:
   listener validation/material behavior, provenance for boundary-persistent
   separation/recontact if required, and Rapier3D support or explicit mixed-owner
   rejection. New transient pairs with both bodies destroyed before capture
   still fail membership checks; retain lifecycle provenance or defer removal.
   All-rigid scans have no performance/determinism guarantee. Add transactional
   coordinator recovery after a provider failure. This checkpoint supplies the
   conservative sleeper activation policy, but the coordinator must capture old
   endpoints before movement, read new endpoints, activate their union and
   invalidate follower caches after final movement without integrating twice.
   Retain membership until activation; stale members intentionally fail.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and lifecycle on
   ordinary GameObjects beside 3D components: registration, enabled/structural
   handling, validation, body/object mapping and project layers. Current planar
   fixtures still create bodies at the provider seam.
3. Implement D2 scene/prefab schema/migration gates before persisting Transform
   owner policy. Add prepare/capture/solve/readback/follower-refresh/single-commit
   coordination to Scene. Retain authority on backend failure, acknowledge
   committed Transform versions, queue post-capture edits and reset interpolation/
   rollback on owner/effective-motion changes. Scene still solves the worlds
   separately; TransformData has no owner policy.
4. Apply effective follower types/targets each tick; test actual same-GameObject
   dual bodies under both owners, velocity-retaining teleports, parenting and
   reparenting, moving ancestors, singular/sheared parents, off-plane pose
   preservation and follower joint limitations. Math/adapter tests remain
   distinct from dual-body coordinator conformance.
5. Map final planar contacts to authored GameObjects after final refresh.
   Complete common-pattern managed authoring/action/query APIs in public
   degrees, diagnostics and debug draw; regenerate bindings. Test scene/prefab/
   project persistence, references/migration/reload, feature-by-feature authored
   conformance, independent mixed worlds and standalone delivery. D3c callback
   dispatch remains a separate item.

No full authored D3b conformance, component persistence, interactive editor,
loose export, NativeAOT, replay/networking, combined real Rapier3D engine or
non-Linux pass is claimed. Full supported build/execution matrix remains at
D13a. D3b stays unchecked; no other checklist item started.

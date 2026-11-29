# D3b checkpoint: native rigid membership

Verified portion, 2026-11-27. **D3b remains open.** Resumes the
[geometric reconciliation checkpoint](rigid-reconciliation.md) at local commit
`c6d2c2cef2dd5f2760cfa5d5cb3777d929ff378f` in the clean registered
`feature/2d-suite` worktree. Reviewed baseline ancestry
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` passed; no setup needed.
Read the Desktop roadmap, source AGENTS.md, ARCHITECTURE.md, accepted D2
contract and prior checkpoint before editing.

## Implemented scope

The previous reducer could reject an otherwise valid scene capture when both
members of a pair were created outside the facade, as ragdoll parts are.
`tn_physics_rigid_body_ids` now enumerates the actual Jolt world, returning
sorted full-generation IDs of every rigid body in the broad phase, including
sleepers and native-created bodies. Removed/destroyed bodies and soft bodies
are excluded. Count-only, truncation and invalid-input conventions match the
existing endpoint probe. Repeated reads preserve byte-identical solver state,
activity and listener call counts. Membership reads require the main thread,
between solves, with structural mutation excluded.

The optional `PhysicsBackendWorld.RigidBodyIds` contract returns unsupported by
default. Jolt implements it and allows `ProbeBodyContacts` on native-created
rigid IDs, retaining native stale-generation/broad-phase/type guards.
`ProbeRigidContacts` collects complete world geometry and membership before
replacing either caller output. Any failed enumeration/probe or count mismatch
preserves both outputs. `ProbeTrackedContacts` remains available with its
original, explicitly incomplete scope. Other backends do not silently fall
back to that incomplete set.

`PhysicsRigidContacts.Capture` now uses this complete snapshot and membership
for event eligibility. Native-only pairs participate in the existing geometric
Enter/Stay/Exit reducer, including sleeping cache eviction, destruction and
slot reuse. The original ordered stream, legacy collection, geometry provenance,
transactional publication and repeated-tick guards are retained. This does not
change native extension ownership, destruction or facade motion tracking.
Native extension owners still remove their own bodies before world teardown.

No Scene coordinator, authored ECS body/collider/joint components, shared pose
writes, serialization/schema changes, public managed APIs or D3c callbacks were
added. Full build regenerated 731 bindings at ABI `7d53a43cda9c2060`, with no
tracked generated API changes.

## Verification

Linux x64 Debug/JIT only. Commands run at the suite root unless specified.
Raw log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended checkpoint, branch, registration and ancestry verified |
| `python3 tools/test_physics_contact_probe.py` | [GCC warnings-as-errors](native-rigid-membership/native-test.txt) PASS |
| Same with `--sanitize` | [Clang ASan/UBSan/leak detection](native-rigid-membership/native-sanitize.txt) PASS; Jolt/JoltC archives uninstrumented |
| C11 include through stdin with `cc -std=c11 -Wall -Wextra -Werror -Inative -Ithird_party/joltc/include -x c -fsyntax-only -`; existing contact ABI static assertion | [Header/ABI](native-rigid-membership/c-header.txt) PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial full build](native-rigid-membership/engine-build.txt), [final full build and regeneration](native-rigid-membership/engine-build-final.txt) PASS |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Intermediate launcher build](native-rigid-membership/launcher-build.txt) PASS |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](native-rigid-membership/scene-test.txt) PASS: new native-rigid-membership gate, rigid reconciliation and all prior D3b/D3a gates |
| Same launcher/project, `--headless --frames 9000` | [Unchanged D1 baseline](native-rigid-membership/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Initial](native-rigid-membership/player-build.txt), [final Player build](native-rigid-membership/player-build-final.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](native-rigid-membership/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-native-membership-px_dyl0x/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](native-rigid-membership/export-packed.txt) PASS; [destination](native-rigid-membership/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](native-rigid-membership/packed-scene-test.txt) PASS |
| In export, `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](native-rigid-membership/packed-baseline.txt) PASS |

Native tests exercise all rigid motion types, sleepers, removed/readded bodies,
generation reuse, independent worlds with aliasing IDs, empty worlds, buffer
errors/truncation/untouched tails, repeated reads with exact solver snapshots,
and exclusion of an actual Jolt soft cube in a world also containing a rigid
body. Existing geometry/filter/material-independent probe tests also pass.
Host tests create two bodies directly through JoltC (neither facade-tracked),
verify reciprocal complete endpoints versus an empty tracked snapshot, then
Enter, 180 sleeping ticks/Stay, real sleep, destruction/Exit with full 64-bit
object identity, replacement-generation Enter, removal of both historical
endpoints and Clear/reuse. Existing tests retain independent-world, CCD,
legacy-stream and rollback coverage. Injected enumeration failure/count drift,
probe failure/count drift and raw-event errors preserve publication and both
snapshot outputs; retry succeeds.

The [first host run](native-rigid-membership/initial-scene-test.txt) failed because
the direct JoltC fixture retained the default gravity factor and left its
trigger. The existing facade fixtures explicitly use gravityFactor=0; the new
fixture now does the same. Also guarded its Exit-record assertion and made its
PASS marker conditional. One targeted runtime correction; no provider fix was
needed. Final builds and both host/packed gates passed. A first C-header syntax
command compiled the header as the main translation unit and was rejected for
`#pragma once` under warnings-as-errors; the proper include-from-stdin gate
passed. Existing unrelated build warnings and expected Missing2D diagnostics
remain. Rapier3D runtime gates explicitly SKIP because its archive is absent.

## Exact remaining work

1. Finish follower contact semantics before installing the reducer: listener
   validation/material behavior, waking sleeping peers after follower movement,
   provenance for boundary-persistent separation/recontact if required,
   Rapier3D support or explicit mixed-owner rejection, and failure recovery.
   Geometry still bypasses listener validation/overrides. Boundary-persistent
   raw cache churn still becomes one Stay. New transient pairs with both bodies
   destroyed before capture still reject as outside membership/history; keep
   stable membership until capture or add lifecycle provenance. All-rigid scans
   have no performance/determinism guarantee. Apply cache invalidation after
   final follower changes without integrating twice.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and lifecycle on
   ordinary GameObjects beside 3D components: registration, enabled/structural
   handling, validation, body/object mapping and project layers. Current planar
   fixtures still create bodies at the provider seam.
3. Implement D2 scene/prefab schema/migration gate before persisting shared
   Transform owner policy. Add prepare/capture/solve/readback/follower-refresh/
   single-commit coordination to Scene. Retain authority on backend failures,
   acknowledge committed Transform versions, queue post-capture edits and reset
   interpolation/rollback on owner/effective-motion changes. Scene still solves
   both worlds separately; TransformData has no owner policy.
4. Apply effective follower types/targets each tick; test actual same-GameObject
   dual bodies under both owners, velocity-retaining teleports, parenting and
   reparenting, moving ancestors, singular/sheared parents, off-plane pose
   preservation and follower joint limitations. Existing math/adapter tests
   remain distinct from dual-body coordinator conformance.
5. Map final planar contacts to authored GameObjects after final refresh.
   Complete common-pattern managed authoring/action/query APIs in public
   degrees, diagnostics and debug draw; regenerate bindings. Test scene/prefab/
   project persistence, references/migration/reload, feature-by-feature authored
   conformance, independent mixed worlds and standalone delivery. D3c callback
   dispatch remains a separate item.

No full D3b conformance, component persistence, interactive editor, loose export,
NativeAOT, replay/networking, combined real Rapier3D engine or non-Linux pass is
claimed. Full supported build/execution matrix remains at D13a. D3b stays
unchecked; no other checklist item started.

Removed only the launcher's generated engine-path line. All tracked baseline
fixture bytes match HEAD. Source dirty-dev tracked binary-diff SHA-256 remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Source/compiler/Rapier worktrees remain intact. Desktop roadmap records commands,
outcomes and the local checkpoint commit. Resume the remaining work above.

# D3b checkpoint: live planar rotation locking

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `d1359c4bd0059dbec4835b0982c3d7b738c8345e`, after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [previous checkpoint](live-continuous.md) and persistence prerequisites
in [source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetFreezeRotation` and its Beef/native adapters change a live
body's angular Z lock. The native ABI rejects values other than 0/1. Changed
values wake dynamic bodies; equal assignments preserve sleep. Enabling stops
existing dynamic spin immediately. Locked dynamics accept linear velocity but
clamp angular velocity assignments to zero. Unlocking restores rotational
inertia without restoring discarded spin. Angular forces/impulses cannot spin
a locked dynamic body. Queued torque remains subject to the lock at integration;
unlocking before that solve lets the queued torque act. Other axis bits are
preserved. No body/collider/joint recreation, integration or contact publication.
Main thread between solves only; false for invalid handles/provider failure.
The unavailable-provider stub fails safely.

Pose, linear motion, pending forces/torque/kinematic targets, mass, gravity,
damping, CCD, query identity/layers and ordered events survive edits. Static and
kinematic bodies retain the lock through later dynamic transitions. Kinematic
targets and explicit teleports can still set angle; a freeze constrains dynamic
response rather than authoring poses. Body motion transitions retain their
existing clearing rules.

The pinned provider's `src/dynamics/rigid_body.rs::set_locked_axes` only updates
mass properties, leaving existing angular velocity intact. The first fixture
caught ongoing spin after locking ([initial failure](live-rotation-lock/native-initial-spin.txt)).
The adapter now clears dynamic spin on enable and clamps subsequent velocity
assignments. This also applies to creation-time locks. An existing material
fixture intentionally set angular velocity on a frozen body and expected it
back ([initial regression](live-rotation-lock/native-initial-material.txt));
it now explicitly unlocks before setting spin, retaining its original test of
material edits preserving angular velocity.

No provider patch, authored component, persistence field/schema/minimum revision,
shared-pose coordinator, public managed API or D3c dispatch added. Authored
synchronization and follower authority enforcement remain pending.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated. Raw
logs: [live-rotation-lock/](live-rotation-lock/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-rotation-lock/native-test.txt) PASS, all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-rotation-lock/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-rotation-lock/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-rotation-lock/scene-test.txt) PASS new rotation-lock and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-rotation-lock/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-rotation-lock/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-rotation-lock/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-rotation-lock/export-packed.txt) PASS; [exact command](live-rotation-lock/export-command.txt), [destination](live-rotation-lock/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-rotation-lock/packed-scene-test.txt) and [baseline](live-rotation-lock/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; `python3 -m py_compile tools/test_physics2d_surface.py` | [Header](live-rotation-lock/c-header.txt) and Python PASS |
| Explicit gates, fixture bytes, source fingerprint, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-rotation-lock/verification.txt) PASS |

Native tests compare live locks against creation-time settings through actual
integration on solid/sensor bodies, retaining mass, gravity, damping, queued
force/torque, one-tick reset, joints, CCD, query identity and layers. They cover
locking existing spin, angular assignments while locked, unlock/relock inertia,
translation remaining free, explicit teleports, sleep/no-op/wake, stored locks
through static/kinematic transitions, pending rotating targets, ordered events
and refresh, null/zero/stale/foreign IDs, malformed booleans and teardown. Beef
exercises creation equivalence, force retention, inertia restoration, relocking,
sleep, target/teleport behavior, event retention, independent worlds and teardown
through the real adapter.

Host/packed D1 tests retain y=0.4800, Ground contact, trigger Enter/Exit,
ray/hierarchy, Start once and Destroy. Existing compiler warnings and expected
refusal diagnostics remain. Actual combined Rapier3D runtime gates SKIP because
its archive is not linked. Authored-feature/shared-body conformance, interactive
editor, new loose export, NativeAOT, replay/networking and non-Linux execution
remain unverified. Full supported build/execution matrix stays D13a. Existing
project round-trip gates pass; no authored planar persistence claimed.

## Exact remaining work

1. Persistence prerequisites in [source changes](source-changes.md): immutable
   whole-world documents/stand-ins, staging/publication, full rollback/crash
   recovery/cleanup, emptied-cell deletion, failed restoration, termination and
   external-writer races; real asset decode/adoption completion; immediate
   preview invalidation, offline reassignment/global cross-cell/orphan handling;
   minimum-revision activation, transactional project metadata, selected-engine/
   player compatibility and ordered migrations.
2. Dedicated Rigidbody2D/Collider2D/Joint2D ECS configuration/runtime data beside
   3D on ordinary GameObjects; shared registration/query/lifecycle/validation,
   layer/body mapping, material assets, authored joints and complete scene/prefab/
   project persistence. Wire live filters/materials/gravity/damping/continuous/
   rotation locking into authored synchronization. Remaining live controls
   include mass and sleep policy; material combine-rule authoring is pending.
3. Persist shared Transform ownership and implement Scene capture/prepare/solve/
   readback/follower-refresh/single-commit orchestration. TransformData still has
   no owner policy; Scene still solves worlds separately. Resolve follower
   listener/material/recontact/waking/recovery policy, plus Rapier3D support or
   explicit mixed-owner rejection. Enforce follower action authority and surface
   full-CCD limitations through authored/managed APIs.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every D3b feature,
   same-GameObject teleport/parent/off-plane pose, owner transitions/follower
   joints, dimension-local contacts/queries, debug draw and error reporting.
   Provider tests do not replace those gates. Keep D3c dispatch separate.

Do not repeat completed live rotation-lock/continuous/damping/gravity/material/
filter work or previously verified streaming fixes. Full binding generation
precedes Player compilation. D3b stays unchecked with identical wording;
no other item started.

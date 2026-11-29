# D3b checkpoint: live planar mass

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `9a463d0328be349f04f57df8689d0a0d6fc54ec5`, after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [previous checkpoint](live-rotation-lock.md) and persistence prerequisites
in [source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetMass` and its Beef/native adapters edit a live body's finite
positive mass in kilograms, matching configured creation's single collider.
The adapter recomputes body mass properties immediately: linear and angular
impulses issued before the next solve already use the new mass and inertia.
It preserves velocity, rather than momentum. It leaves pose, pending force,
torque and kinematic target, shape/offset, joints, other settings, body/query
identity, collision layers and ordered events intact. Changes wake dynamics;
equal values preserve sleep. Static/kinematic bodies store the mass for a later
dynamic transition. Rotation locks remain effective through recomputation and
unlocking restores the new inertia. Main thread between solves only; false for
invalid values/handles/provider failure. The unavailable-provider stub fails safely.

No provider patch, compound mass distribution, authored component, persistence
field/schema/minimum revision, shared-pose coordinator, public managed API or
D3c dispatch added. Authored synchronization and follower authority enforcement
remain pending. This provider contract currently has one collider per body;
future compound authoring must define total-mass distribution explicitly.

The first native run failed a query assertion because the ray passed through
the body origin rather than the offset circle's center after rotation. The test
now computes the collider center from the body pose and local offset. No adapter
change was needed. [Initial diagnostic](live-mass/native-initial-query.txt).

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.
Raw logs: [live-mass/](live-mass/).

| Command | Result/evidence |
|---|---|
| `git status --short`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-mass/native-test.txt) PASS, all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-mass/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-mass/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-mass/scene-test.txt) PASS new mass and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-mass/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-mass/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-mass/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-mass/export-packed.txt) PASS; [exact command](live-mass/export-command.txt), [destination](live-mass/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-mass/packed-scene-test.txt) and [baseline](live-mass/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; `python3 -m py_compile tools/test_physics2d_surface.py` | [Header](live-mass/c-header.txt) and Python PASS |
| Explicit gates, fixture bytes, source fingerprint, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-mass/verification.txt) PASS |

Native tests compare live changes with creation-time mass across box/circle/
capsule shapes and solid/sensor bodies using real integration, linear/angular
impulses, queued force/torque, damping and gravity, including offset colliders.
They cover edits before first solve, rotation locks/unlocking, joint retention,
CCD and query layers/identity, no-op sleep/change waking, static/kinematic
settings and pending targets, dynamic transitions, ordered events and refresh,
one-tick force/torque reset, null/zero/stale/foreign IDs, invalid floats and
teardown. Beef exercises immediate impulse/inertia response, creation equivalence,
retained forces/state, sleep, target/transition behavior, query identity,
events/refresh, validation, independent worlds and teardown through the adapter.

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
   rotation locking/mass into authored synchronization. Remaining live controls
   include sleep policy; material combine-rule authoring is pending.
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

Do not repeat completed live mass/rotation-lock/continuous/damping/gravity/material/
filter work or previously verified streaming fixes. Full binding generation
precedes Player compilation. D3b stays unchecked with identical wording;
no other item started.

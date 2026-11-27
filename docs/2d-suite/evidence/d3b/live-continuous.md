# D3b checkpoint: live planar continuous collision

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `833d4bb9df3187e4842f3e54a753cd217820c0ef`, after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [previous checkpoint](live-damping.md) and persistence prerequisites
in [source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetContinuous` and its Beef/native adapters change a live body's
full (bullet) CCD flag. The native ABI rejects values other than 0/1. Changed
values wake dynamic bodies; equal assignments preserve sleep. Static/kinematic
bodies store the flag through subsequent dynamic transitions. Edits preserve
body/collider/joint identity, pose, velocity, mass, gravity, damping, queued
force/torque/kinematic targets, query layers and existing ordered events. They
neither integrate nor publish contacts. Main thread between solves only; false
for invalid handles/provider failure. The unavailable-provider stub fails safely.

The pinned Rapier `src/dynamics/rigid_body.rs::enable_ccd` documents an important
provider distinction: fast dynamics sweep fixed colliders automatically with
the current integration settings. Full CCD extends this to kinematic/dynamic
non-bullet bodies; two bullets can still tunnel through each other. The existing
fixed-wall test comment now reflects that contract. Sensors report swept
transitions without blocking. Disabling full CCD does not disable automatic
fixed-collider sweeps. No new provider patch or integration setting was needed.

No authored component, persistence field/schema/minimum revision, shared-pose
coordinator, public managed API or D3c dispatch added. Authored synchronization
and follower authority enforcement remain pending.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated. Raw
logs: [live-continuous/](live-continuous/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-continuous/native-test.txt) PASS, all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-continuous/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-continuous/engine-build.txt) PASS, native/Beef/managed/language service; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-continuous/scene-test.txt) PASS new continuous and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-continuous/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-continuous/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-continuous/exporter-build.txt) PASS; tools/dotnet_sdk.py selects the SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-continuous/export-packed.txt) PASS; [exact command](live-continuous/export-command.txt), [destination](live-continuous/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-continuous/packed-scene-test.txt) and [baseline](live-continuous/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; `python3 -m py_compile tools/test_physics2d_surface.py` | [Header](live-continuous/c-header.txt) and Python PASS |
| Explicit gates, fixture bytes, source fingerprint, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-continuous/verification.txt) PASS |

Native fixtures compare live edits against creation-time flags through actual
solves, for fixed/kinematic/dynamic barriers and solid/sensor colliders in
independent worlds. At 400 m/s, non-bullet kinematic/dynamic barriers are crossed
with full CCD off (x=3.6667) and stop the projectile with it on (x=-0.2950).
Sensors produce swept Enter/Exit with no endpoint pair. Fixed barriers stop the
projectile regardless of full CCD. Both flag directions retain motion,
force/torque and one-tick reset, other dynamics coefficients, joint/query IDs
and layers; sleep/no-op/wake, pending targets and dynamic transitions, null/zero/
stale/foreign IDs, malformed boolean values, events and teardown are covered.
Contact refresh can append legitimate endpoint transitions after solid sweeps;
its original event prefix must survive. Beef covers repeated flag changes on
the same body, moving-type sensor sweeps, creation equivalence, sleep, targets,
force/torque, world isolation and teardown through the real adapter.

Initial invocations caught three test/compilation issues: signed native boolean
comparison under Werror ([initial native compile](live-continuous/native-initial-compile.txt));
an overly strict assertion that refresh could not append a solid sweep's
endpoint transitions ([initial refresh](live-continuous/native-initial-refresh.txt));
and native-style event field names in Beef
([initial Beef compile](live-continuous/engine-initial-compile.txt)). The first
host fixture also compared default-density and configured-total-mass bodies;
using identical configured masses corrected its force comparison
([initial host run](live-continuous/scene-initial-mass.txt)). Final passes use
the corrected tests and implementation.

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
   project persistence. Wire live filters/materials/gravity/damping/continuous
   into authored synchronization. Remaining live controls include mass, sleep
   policy and rotation locks; material combine-rule authoring remains pending.
3. Persist shared Transform ownership and implement Scene capture/prepare/solve/
   readback/follower-refresh/single-commit orchestration. TransformData still has
   no owner policy; Scene still solves worlds separately. Resolve follower
   listener/material/recontact/waking/recovery policy, plus Rapier3D support or
   explicit mixed-owner rejection. Enforce follower action authority and surface
   the provider's full-CCD limitations explicitly through authored/managed APIs.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every D3b feature,
   same-GameObject teleport/parent/off-plane pose, owner transitions/follower
   joints, dimension-local contacts/queries, debug draw and error reporting.
   Provider tests do not replace those gates. Keep D3c dispatch separate.

Do not repeat completed live continuous/damping/gravity/material/filter work or
previously verified streaming fixes. Full binding generation precedes Player
compilation. D3b stays unchecked with identical wording; no other item started.

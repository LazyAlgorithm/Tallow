# D3b checkpoint: world-space planar point forces

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `fef825d568081d41eab550591fae713f1a83dbf2` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [live sensor checkpoint](live-sensor.md) and persistence prerequisites
in [source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.PushAtPoint` and Beef/native adapters apply a world-space force
(operation 0, N) or impulse (operation 1, Ns) at a world-space point. This extends
the existing central force/impulse and torque actions, using the provider's
current center of mass, including collider offset, body rotation, live mass and
teleports. Forces and their torque accumulate for one fixed tick; impulses change
velocity immediately. Actions wake dynamic bodies and respect angular locks.
They retain body/collider/joint identity, settings and current contact events.

Calls reject nondynamic, invalid, stale or foreign body IDs, unsupported operations,
nonfinite vectors/points and overflowing float lever-arm/cross-product arithmetic
before mutation. Unavailable-provider stubs fail safely. Main thread between
solves only. This internal action API does not enforce follower authority yet;
the pending authored coordinator must reject nonauthoritative actions before
calling it, as with the existing central force API.

No authored component/schema, persisted owner, pose coordinator, public managed
API or D3c callback added. No provider patch or external source edit. Generated
managed ABI remains unchanged. This is not complete D3b feature conformance.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.
Raw logs: [point-forces/](point-forces/).

| Command | Result/evidence |
|---|---|
| `git status --short`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended worktree, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](point-forces/native-test.txt) PASS all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](point-forces/native-sanitize.txt) PASS; Rust archive uninstrumented |
| Final extended point fixture compiled with the same Clang sanitizer flags and run with `ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1` | [Final point sanitizer](point-forces/point-sanitize-final.txt) PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](point-forces/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](point-forces/scene-test.txt) PASS new point-force and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](point-forces/baseline-headless.txt) PASS |
| After binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](point-forces/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](point-forces/exporter-build.txt) PASS; SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](point-forces/export-packed.txt) PASS; [exact command](point-forces/export-command.txt), [destination](point-forces/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](point-forces/packed-scene-test.txt) and [baseline](point-forces/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; `python3 -m py_compile tools/test_physics2d_surface.py` | [Header](point-forces/c-header.txt) and Python PASS |
| Gate assertions, tracked fixture bytes, source fingerprint, ancestry, evidence links, roadmap/checklist preservation and whitespace | [Verification](point-forces/verification.txt) PASS |

Native coverage checks exact linear/angular impulse values for offset circles,
rotated centers of mass, signed lever arms and immediate live mass changes.
Point forces/impulses match independent central actions plus computed torque for
box/circle/capsule shapes and solid/sensor bodies over multiple real ticks.
Coverage includes accumulation and one-tick reset, teleported centers of mass,
query identity/layers, sleep/wake and invalid-call sleep preservation, angular
locks, nondynamic rejection, retained contact/event and joint handles, queued
force preservation through rejected calls/query refresh, null/stale/foreign IDs,
nonfinite input in each coordinate, overflowing cross products and teardown.
Beef host/packed tests check the public internal contract's numerical inertia,
mass edits, reference-world integration, reset, errors, sleep and locks.

The first native comparison accidentally placed two bodies at the same pose in
one world, causing real collision response. Isolated the final comparison world;
[initial diagnostic](point-forces/native-initial.txt) retained. The first Beef
build exposed expression-local variable scope in the new fixture; declared the
velocity outside the assertion. [Initial build](point-forces/build-initial.txt)
retained. Neither failure required a production workaround.

Host/packed D1 retain y=0.4800, Ground contact, trigger Enter/Exit, ray/hierarchy,
Start once and Destroy. Existing compiler warnings and expected refusal
diagnostics remain. Actual combined Rapier3D runtime gates SKIP (archive not
linked). Authored/shared-owner, interactive editor, new loose export, NativeAOT,
replay/networking and non-Linux execution remain unverified. Existing project
round-trip gates pass; authored planar persistence remains absent. Full
supported build/execution matrix stays D13a.

## Exact remaining work

1. Persistence prerequisites in [source changes](source-changes.md): immutable
   whole-world document/stand-in preparation, staging/publication, complete
   rollback/crash recovery/cleanup, emptied-cell deletion, failed restoration,
   termination and external-writer races; actual asset-dependent completion;
   immediate preview invalidation, offline reassignment and global cross-cell/
   orphan handling; minimum-revision activation, transactional project metadata,
   selected-engine/player compatibility and ordered/idempotent migrations.
2. Dedicated Rigidbody2D/Collider2D/Joint2D ECS configuration/runtime data beside
   3D on ordinary GameObjects, shared registration/query/lifecycle/validation,
   layers/body mapping, material assets, authored joints and complete scene/
   prefab/project persistence. Wire completed live filters/sensor conversion,
   material coefficients/combine rules, gravity/damping/CCD/rotation locking/
   mass/sleep policy into authored synchronization. Compound mass and per-collider
   materials remain. Expose point actions through authored/managed APIs.
3. Persist Transform ownership and implement Scene capture/prepare/solve/readback/
   follower-refresh/single-commit orchestration. TransformData still has no owner
   policy; Scene still solves worlds separately. Resolve follower listener/
   material/recontact/waking/recovery and action authority (including point
   actions), plus Rapier3D support or explicit mixed-owner rejection. Surface
   provider full-CCD limitations.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every listed D3b feature,
   same-GameObject teleport/parent/off-plane/owner-transition/follower-joint tests,
   dimension-local contacts/queries, debug draw and error reporting. Provider/
   contact-reconciliation tests do not replace these gates. D3c dispatch separate.

Do not repeat completed point actions/live controls or prior verified streaming
fixes. Full binding generation precedes Player compilation. D3b stays unchecked
with identical wording; no other item started.

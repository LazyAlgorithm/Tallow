# D3b checkpoint: live solid/trigger conversion

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `572c8070e3a3e7c9409c404badffe69af1c027ac` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [combine rules](combine-rules.md) and persistence prerequisites in
[source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetSensor` and its Beef/native adapters change an existing
collider between solid and trigger behavior. Body/collider/joint identity, pose,
motion, mass/settings, pending forces/targets and current events survive. Same
values preserve sleep. The native ABI rejects values other than 0/1, invalid,
stale and foreign body IDs; the unavailable-provider stub returns failure.
Main thread between solves only. No provider patch or external source edit.

Ray/overlap/cast sensor filtering sees the new classification immediately.
Contact classification changes at the next solve or post-solve contact refresh:
old-kind Exit precedes new-kind Enter, retaining IDs without a removal flag.
Repeated refresh is idempotent; query preparation does not consume the edit.
The existing Flecs contact reconciliation publishes the corresponding typed
transitions, with one Stay on the next tick. No managed callback dispatch added.
A sleeping body supported by a floor converted to a trigger wakes and falls;
restoring the solid floor restores physical collision response.

This is an internal provider surface and contact-reconciliation checkpoint.
No authored Rigidbody2D/Collider2D/Joint2D configuration/state, persisted owner,
shared-pose coordinator, serialized field/revision or public managed API added.
Authoring/synchronization and full same-GameObject conformance remain pending.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.
Raw logs: [live-sensor/](live-sensor/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended worktree, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-sensor/native-test.txt) PASS all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-sensor/native-sanitize.txt) PASS; Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-sensor/engine-build.txt) PASS first build, regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060` and no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-sensor/scene-test.txt) PASS new live-sensor and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-sensor/baseline-headless.txt) PASS |
| After generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-sensor/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-sensor/exporter-build.txt) PASS; SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-sensor/export-packed.txt) PASS; [exact command](live-sensor/export-command.txt), [destination](live-sensor/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-sensor/packed-scene-test.txt) and [baseline](live-sensor/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; Python syntax | [Header](live-sensor/c-header.txt) and [verification](live-sensor/verification.txt) PASS |
| Explicit gates, baseline/source preservation, ancestry, evidence links and whitespace | [Verification](live-sensor/verification.txt) PASS |

Native coverage includes all three supported shapes through both solve and
refresh classification changes; solid-only and sensor-inclusive ray/overlap/
cast queries; ordered canonical transitions without spurious removal; current
contact kind, query-refresh preservation and refresh idempotence; all three
motion types, retained velocity/force and one-tick force reset, mass/impulse,
CCD status, joint handles, pending kinematic targets/type transitions, no-op
sleep, real sleeping-support removal and restored collision response, independent
worlds, input validation, slot reuse and teardown. The first test run incorrectly
created a joint between two nondynamic bodies, which the contract rejects;
[initial diagnostic](live-sensor/native-initial.txt) retained. Corrected the
fixture to use a distant dynamic peer; no production change was needed.
Beef exercises conversion, immediate queries, ordered typed Flecs Exit/Enter,
next-tick Stay, isolated worlds and removal through the public planar contract.

Host/packed D1 tests retain y=0.4800, Ground contact, trigger Enter/Exit,
ray/hierarchy, Start once and Destroy. Existing warnings and expected refusal
diagnostics remain. Actual combined Rapier3D runtime gates SKIP (archive not
linked). Authored/shared-owner conformance, interactive editor, new loose
export, NativeAOT, replay/networking and non-Linux execution remain unverified.
Existing project round-trip gates pass; authored planar persistence remains
absent. Full supported build/execution matrix stays D13a.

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
   prefab/project persistence. Wire completed live filters, sensor conversion,
   material coefficients/combine rules, gravity/damping/CCD/rotation locking/
   mass/sleep policy into authored synchronization. Compound mass and per-collider
   materials remain.
3. Persist Transform ownership and implement Scene capture/prepare/solve/readback/
   follower-refresh/single-commit orchestration. TransformData still has no owner
   policy; Scene still solves worlds separately. Resolve follower listener/
   material/recontact/waking/recovery and action authority, plus Rapier3D support
   or explicit mixed-owner rejection. Surface provider full-CCD limitations.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every listed D3b feature,
   same-GameObject teleport/parent/off-plane/owner-transition/follower-joint tests,
   dimension-local contacts/queries, debug draw and error reporting. Provider/
   contact-reconciliation tests do not replace these gates. D3c dispatch separate.

Do not repeat completed live controls/combine rules or prior verified streaming
fixes. Full binding generation precedes Player compilation. D3b stays unchecked
with identical wording; no other item started.

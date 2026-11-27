# D3b checkpoint: live planar material coefficients

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `e7f85eec316b2511e88a980987111258cc0cb96b` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [live filters](live-filters.md) and [source changes](source-changes.md).
Reviewed baseline `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` is an ancestor.
No setup or external source-worktree changes were needed.

## Change and provider finding

`PhysicsWorld2D.SetFriction` and `SetRestitution` now edit independent coefficients
on a live collider through native and Beef adapters. Finite friction >=0 and
restitution in [0,1] match creation validation; invalid/stale/foreign IDs and
provider failure return false. Body/collider and joint handles, other settings,
pose, velocity, pending force, targets, query membership and existing ordered
events survive. Each call edits one coefficient; these are not a combined
transaction. The default average combine rule remains unchanged. No-op edits
preserve sleep. Calls are main-thread, between solves.

The original provider could retain obsolete combined coefficients through
contact recycling: the first regression failed when live friction returned from
2 to 0 on an existing contact. The pin's material setters did not flag any
narrow-phase change. A separate planar provider patch now marks actual changes
with MATERIAL. Existing narrow-phase maintenance recomputes contacts, bypasses
recycling and wakes existing contact peers on the next solve; setters do not
integrate, publish events or immediately wake bodies. Equal assignments do not
set this flag. Contact/query refresh between material edits and solve also
passes. Contact geometry and constraint equations remain the provider's own.

The patch also marks changes from the provider's existing combine-rule setters
for consistency; Tallow does not expose those setters in this checkpoint, and
combination-mode runtime conformance is not claimed. The patch only applies in
`build/rapier2d-source` via the planar builder. Shared binding-only patches and
Rapier3D build code remain unchanged. The README documents patch maintenance and
the required archive/native rebuild. No authored material asset, ECS authoring,
managed material API, schema/revision or D3c callback dispatch was added.

## Verification

Linux x64 Debug/JIT packed only. Commands from the suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed baseline `git merge-base --is-ancestor` | Intended clean branch, worktree registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` with original archive | [Regression](live-materials/native-test.txt) FAIL at restored-zero friction on an existing contact |
| `python3 tools/build_rapier2d.py --source /home/zerker24/rapier-src` | [Provider build](live-materials/provider-build.txt) PASS; isolated clone only, locked pin/dependencies |
| Same builder again | [Idempotent rebuild](live-materials/provider-rebuild.txt) PASS; new patch already applied |
| Fresh pinned core files, `git apply --check`, apply, reverse check; C11 header include; Python py_compile | PASS in [verification](live-materials/verification.txt) |
| `python3 tools/test_physics2d_surface.py` after provider fix | [Native suite](live-materials/native-test-final.txt) PASS; GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leak suite](live-materials/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial build](live-materials/engine-build.txt) caught unassigned test-local output; one targeted initialization fix. [Final full build](live-materials/engine-build-final.txt) PASS; regenerated 731 bindings at unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](live-materials/scene-test.txt) PASS, including new live-materials and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-materials/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](live-materials/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](live-materials/exporter-build.txt) PASS, tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-materials/export-packed.txt) PASS; [exact command](live-materials/export-command.txt), [output](live-materials/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-materials/packed-scene-test.txt) and [baseline](live-materials/packed-baseline.txt) PASS |
| Explicit gates/no failures, tracked fixture bytes, source fingerprint, ancestry, links and whitespace | [Verification](live-materials/verification.txt) PASS |

New native tests exercise friction 0 -> 2 -> 0 on an existing sliding contact,
resting/sleeping contact activation without spurious Enter/Exit, repeated equal
assignments without waking, friction/restitution independence, reimpact after
rest and live restitution 0/1 (peak vertical velocity 0.000/8.106 m/s). They
cover all three body types, solids/sensors, retained pose/velocity/pending force,
original joint handles/exclusion, query identity, invalid finite/range/NaN/Inf
inputs, zero/null/foreign/stale/replaced handles and world teardown. Beef gates
exercise real native signatures, sliding/reimpact behavior, state/events,
world isolation, invalid input, removal and repeated sleeping no-op sync.

Prior native and host/packed gates pass. Both baseline runs retain settled
y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and
Destroy. Existing warnings and deliberate refusal diagnostics remain. Actual
combined Rapier3D gates SKIP because its archive is not linked. No authored
materials/components, same-GameObject mixed-owner conformance, interactive
editor, new loose export, NativeAOT, replay/networking or non-Linux pass is
claimed. The full supported build/execution matrix remains D13a.

## Exact remaining work

1. Continue [source-changes.md](source-changes.md)'s persistence prerequisites:
   immutable whole-world document/stand-in preparation, staging/publication,
   full rollback/crash recovery/cleanup, emptied-cell deletion, failed restore,
   termination and external-writer races. Exercise real asset decode/adoption
   completion. Finish immediate preview invalidation, offline reassignment,
   global cross-cell/orphan handling, minimum-revision activation, transactional
   metadata, selected-engine/player compatibility and ordered migrations.
2. Add dedicated Rigidbody2D/Collider2D/Joint2D ECS configuration/runtime data
   on ordinary GameObjects beside 3D components. Integrate shared registration,
   queries/lifecycle/validation, body mapping, project layer mapping, full
   scene/prefab/project persistence, material assets and authored joints. Wire
   live filters/materials into synchronization. Live dynamics settings and
   combine-rule authoring/conformance remain pending. Add managed component,
   action and query APIs with degree conversion; regenerate bindings.
3. Persist shared Transform owner policy and implement Scene capture/prepare/
   solve/readback/follower-refresh/single-commit orchestration. TransformData
   still has no owner; Scene still solves worlds separately. Resolve listener/
   material/recontact/waking/recovery semantics for shared followers and
   Rapier3D support or explicit mixed-owner rejection. This planar material
   fix does not resolve Jolt listener material policy.
4. Complete authored-feature host/standalone conformance for all D3b features,
   dual-body teleports/parenting/off-plane pose, owner transitions, follower
   joints, dimension-local contacts/queries, debug draw and diagnostics. Provider
   tests do not substitute for those gates. Keep D3c gameplay dispatch separate.

Do not repeat completed live filtering/material coefficients or prior verified
streaming fixes. Finish full binding generation before Player compilation.
D3b stays unchecked with identical checklist wording; no other item started.

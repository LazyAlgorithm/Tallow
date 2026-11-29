# D3b checkpoint: live planar sleep policy

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `de02e8e757054e6e99c67c68a25463129f4b1d67` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [previous checkpoint](live-mass.md) and persistence prerequisites in
[source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetAllowSleep` and its Beef/native adapters edit a live body's
sleep policy without rebuilding it. Disabling automatic sleep wakes dynamics;
enabling restores the provider's default linear/angular sleep thresholds while
preserving motion and existing sleep state. Equal values preserve the settling
timer, so authored synchronization can apply the same configuration every tick
without preventing sleep. Static/kinematic bodies retain the policy for later
dynamic transitions. Pose, pending forces/torque/targets, joints, settings,
query/body identity, layers and ordered events remain intact. Main thread
between solves only; invalid booleans/handles/provider failure return false.
The unavailable-provider stub fails safely. Explicit sleep now refuses a body
with sleeping disabled, without clearing its motion; explicit wake is unchanged.
This also applies to creation-time `allowSleep = 0`.

The pin has no live C sleep-policy accessor. A separate planar-only binding
extension in `third_party/rapier2d/provider-changes/0002-live-sleep-policy.patch`
adds a getter and setter using activation change tracking and normal dynamic
wake-up. It applies only to the ignored isolated clone used by the planar
builder; shared binding patches, the Rapier3D build and external sources are
unchanged. Recheck/retire on pin updates. No provider solver change, authored
component, persistence field/schema/minimum revision, shared-pose coordinator,
public managed API or D3c dispatch added. Authored synchronization and follower
authority enforcement remain pending.

The first provider build exposed the binding's nested status-return convention:
`ffi_value` needs an inner `ffi` closure. Corrected by following existing handle
accessors; [initial diagnostic](live-sleep-policy/provider-build-initial.txt).
Optional rustfmt was unavailable; formatted the extension manually. Final
provider build, native suites and full engine relink use the final patch.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.
Raw logs: [live-sleep-policy/](live-sleep-policy/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/build_rapier2d.py` | [Provider](live-sleep-policy/provider-build.txt) PASS; applies isolated planar patch, locked enhanced-determinism build |
| `python3 tools/test_physics2d_surface.py` | [Native](live-sleep-policy/native-test.txt) PASS, all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-sleep-policy/native-sanitize.txt) PASS; bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-sleep-policy/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-sleep-policy/scene-test.txt) PASS new sleep-policy and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-sleep-policy/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-sleep-policy/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-sleep-policy/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-sleep-policy/export-packed.txt) PASS; [exact command](live-sleep-policy/export-command.txt), [destination](live-sleep-policy/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-sleep-policy/packed-scene-test.txt) and [baseline](live-sleep-policy/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; Python syntax; isolated patch reverse check | [Header](live-sleep-policy/c-header.txt) and [verification](live-sleep-policy/verification.txt) PASS |
| Explicit gates, baseline/source preservation, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-sleep-policy/verification.txt) PASS |

Native tests compare live edits with creation-time policy through real settling,
repeated configuration every tick, no-op sleep/timer preservation, disabling a
sleeper and re-enabling automatic sleep. They cover explicit sleep refusal,
retained velocities/forces/torque/CCD/joints, one-tick force reset, edits before
first solve, static/kinematic settings, pending targets and dynamic transitions,
ordered sensor events through refresh, query identity/layers, independent worlds,
invalid booleans/null/zero/stale/foreign IDs and teardown. Beef exercises automatic
settling, no-op timer/sleep, wake/refusal semantics, retained motion/forces/CCD,
target/type transitions, events/refresh, queries, isolation and teardown through
the adapter.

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
   rotation locking/mass/sleep policy into authored synchronization. Compound
   mass distribution and material combine-rule authoring remain pending.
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

Do not repeat completed live sleep-policy/mass/rotation-lock/continuous/damping/
gravity/material/filter work or previously verified streaming fixes. Full binding
generation precedes Player compilation. D3b stays unchecked with identical
wording; no other item started.

# D3b checkpoint: live planar damping

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `1a9d5735a6b2f51670a0f77a05b8fd1a66b8f82a`, after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract and [previous checkpoint](live-gravity-scale.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetLinearDamping/SetAngularDamping` and their Beef/native adapters
independently edit finite nonnegative coefficients, matching creation validation.
Each setter preserves the other coefficient, body/collider/joint identity, pose,
velocity, pending force/torque/kinematic target, gravity, CCD, query identity and
ordered events. Changed coefficients wake dynamic bodies immediately; equal
assignments (including signed zero) preserve sleep. Static/kinematic bodies store
coefficients for later dynamic transitions. Calls run on the main thread between
solves, return false for invalid values/handles/provider failure, and neither
integrate nor publish contacts. The pinned provider's damping setters do not wake
bodies themselves, so the adapter explicitly wakes changed dynamic bodies.

No provider patch, authored component, persistence field/schema/minimum revision,
shared-pose authority check, public managed API or D3c dispatch added. Authored
body synchronization and follower authority enforcement remain pending.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated. Raw logs:
[live-damping/](live-damping/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-damping/native-test.txt) PASS, all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-damping/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](live-damping/engine-build.txt) PASS first attempt; native/Beef/managed/language service; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-damping/scene-test.txt) PASS new damping and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-damping/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-damping/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-damping/exporter-build.txt) PASS; SDK selected through tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-damping/export-packed.txt) PASS; [exact command](live-damping/export-command.txt), [destination](live-damping/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-damping/packed-scene-test.txt) and [baseline](live-damping/packed-baseline.txt) PASS |
| C11 include syntax check with warnings-as-errors; `python3 -m py_compile tools/test_physics2d_surface.py` | [Header](live-damping/c-header.txt) and Python PASS. Initial direct-header compilation hit pragma-once-in-main-file under Werror; corrected the invocation to include the header from stdin, no source change. [Initial invocation](live-damping/c-header-invocation-error.txt) |
| Explicit gates, fixture bytes, source fingerprint, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-damping/verification.txt) PASS |

Native tests compare live coefficients against creation-time coefficients across
zero, fractional, independent and large damping values through repeated actual
integration. They cover removing damping, independent channels, retained motion,
force/torque and one-step force reset, gravity, joint handles, CCD and queries;
static/kinematic settings, pending targets, sensors and subsequent dynamic
transitions; equal-value sleep and changed-value wake, signed zero; unchanged
ordered trigger events across repeated contact/query refresh; world isolation,
invalid NaN/Inf/negative/null/zero/stale/foreign handles and teardown. Beef tests
exercise the real signatures and creation-equivalent decay, channel independence,
sleep, validation, world isolation, kinematic targets and dynamic transitions.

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
   project persistence. Wire live filters/materials/gravity/damping into authored
   synchronization. Remaining live dynamics controls include mass, sleep policy,
   CCD and rotation locks; material combine-rule authoring remains pending.
3. Persist shared Transform ownership and implement Scene capture/prepare/solve/
   readback/follower-refresh/single-commit orchestration. TransformData still has
   no owner policy; Scene still solves worlds separately. Resolve follower
   listener/material/recontact/waking/recovery policy, plus Rapier3D support or
   explicit mixed-owner rejection. Enforce follower action authority.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every D3b feature,
   same-GameObject teleport/parent/off-plane pose, owner transitions/follower
   joints, dimension-local contacts/queries, debug draw and error reporting.
   Provider tests do not replace those gates. Keep D3c dispatch separate.

Do not repeat completed damping/gravity/material/filter work or previously
verified streaming fixes. Full binding generation precedes Player compilation.
D3b stays unchecked with identical wording; no other item started.

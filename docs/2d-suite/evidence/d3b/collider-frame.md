# D3b checkpoint: collider-local orientation for reflected ancestors

Verified portion, 2026-11-27. **D3b remains open.** Resumed the clean registered
`feature/2d-suite` worktree at `2166c59ad23a8f7ba3c7ad9a40fdde4d68173c98`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted
[D2 contract](../../architecture.md), [previous checkpoint](collider-transform.md)
and [persistence prerequisites](source-changes.md). Baseline ancestry verified;
source worktrees remain intact.

## Change and limits

The full `PhysicsColliderTransform2D.Prepare` overload returns collider-local
rotation as well as body pose, dimensions and offset. It compares the complete
world basis against a planar orthogonal shape frame. Reflected ancestors with
rotated children now work when that basis has neither tilt nor shear. Primitive
sizes use absolute scale; offsets use the complete linear world transformation
converted into the shared body's frame. The offset is independent of the
collider-local rotation and must not be rotated by it again. Tilt/shear,
singular/nonfinite hierarchy and nonuniform curved primitives still fail with
typed errors and cleared outputs. Original callers without an angle output
continue to refuse frames requiring collider-local rotation.

`PhysicsWorld2D.CreateConfiguredBody` accepts the local angle in radians, routed
through the additive `tn_physics2d_create_rotated` C entrypoint. The existing
native creation entrypoint delegates with zero local angle. No descriptor layouts
or managed ABI changed. Native validation refuses nonfinite angles and composed
world-center overflow before inserting bodies. Unavailable stubs link and fail
safely. No upstream provider changes. The local angle changes collider geometry;
the body pose and its joint-anchor frame remain the shared Transform frame.

This remains preparation/provider work. No authored component schema, body
synchronizer, live geometry editing, pose ownership, scene coordinator, managed
component API or D3c callback dispatch was installed. Invalid colliders still
need authored disable/diagnostic/recovery policy. General compound shapes,
per-collider materials, nonprimitive geometry and authored joint support remain.

## Verification

Linux x64 Debug/JIT only. Logs: [collider-frame/](collider-frame/).

- Native fixture: 18 combinations of box/circle/capsule, solid/sensor and
  static/kinematic/dynamic motion, each at creation and after a rotated teleport.
  Numerical ray boundaries along the rotated collider axis, offset/COM point
  impulse (zero spin), shared body frame, overlap/cast, query layers/exclusion/
  sensors/world isolation, debug lines, invalid creation atomicity and teardown.
- Host and packed player: 36 primitive/reflection/moving-parent combinations;
  compare both live collider boundary axes directly with the full Transform
  matrix, retain source local channels/version, verify unchanged body pose and
  teardown. Tilt/shear still fail atomically. Previous preparation/error,
  pose-parent, point-action, contact/joint/live-control and persistence gates pass.
- D1 host/player retain y=0.4800, Ground contact, trigger Enter/Exit, ray,
  hierarchy, one Start and Destroy.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration/ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native suite](collider-frame/native.txt) PASS, GCC C++20 warnings-as-errors |
| Same command `--sanitize` | [ASan/UBSan/leaks](collider-frame/native-sanitize.txt) PASS, Clang; Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](collider-frame/engine-build.txt) PASS, 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](collider-frame/scene-test.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](collider-frame/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](collider-frame/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](collider-frame/exporter-build.txt) PASS; SDK selected through tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](collider-frame/export-packed.txt) PASS; [exact command](collider-frame/export-command.txt), [output](collider-frame/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](collider-frame/packed-scene-test.txt) and [baseline](collider-frame/packed-baseline.txt) PASS |
| C11 header include via stdin, Python syntax, gate/baseline/source/ancestry/roadmap/link/whitespace assertions | [Verification](collider-frame/verification.txt) PASS |

No production compiler/runtime failures occurred. A validation command compiling
the header directly as a main C file hit GCC's pragma-once warning under Werror;
corrected to compile a translation unit including the header, which passed.
Existing engine warnings/refusal diagnostics remain. Actual combined Rapier3D
gates SKIP (archive not linked). Interactive editor, new loose export, NativeAOT,
replay/networking, authored planar persistence and non-Linux execution remain
unverified. Full supported build/execution matrix stays at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, complete rollback/crash recovery/cleanup,
   deletion/restoration/termination/external-writer races, real asset completion,
   immediate preview invalidation/offline reassignment/global orphan handling,
   revision activation/transactional metadata/selected-engine gates/idempotent
   migrations. Do not repeat verified streaming fixes.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers/body mapping, material assets/joints
   and full scene/prefab/project persistence. Wire existing live controls and
   point actions into synchronization. Use the full geometry preparation overload
   and pass its collider-local angle at creation; implement invalid-collider
   disable/diagnostic/recovery. Compound mass/per-collider materials remain.
3. Persist shared Transform ownership and install Scene capture/prepare/solve/
   readback/follower-refresh/single-commit coordination, guarded pre-solve parent
   validation, freeze/recovery, late-edit handling, follower listener/material/
   recontact/waking/recovery/action authority (including point actions), and
   Rapier3D support or explicit mixed-owner rejection. TransformData still has no
   owner policy; Scene still solves worlds separately. Surface provider CCD limits.
4. Managed component/query APIs/degree conversion, regenerated bindings, full
   authored-feature and same-GameObject both-body teleport/parent/off-plane/
   owner-transition/follower-joint host/player conformance, dimension-local
   contacts/queries, debug draw, teardown and errors. D3c dispatch stays separate.

Do not repeat completed reflected-frame/geometry/pose adapters, live controls,
point actions or streaming fixes. Full binding generation precedes Player
compilation. Checklist line unchanged and unchecked; no other item started.

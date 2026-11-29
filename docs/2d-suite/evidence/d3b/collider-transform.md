# D3b checkpoint: prepare planar primitive geometry from shared Transforms

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `9ef3651f67622be2ccef0b2ffb287ffe3db1a40c` after reading the
Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract,
[pose-parent checkpoint](pose-parent.md) and [persistence prerequisites](source-changes.md).
The reviewed baseline remains an ancestor; source worktrees were preserved.

## Change and limits

`PhysicsColliderTransform2D.Prepare` converts local box, circle or Y-capsule
geometry and an offset into a backend descriptor and collider-local scaled offset.
It reads the existing shared Transform; it never creates another Transform,
changes any pose channel, registers/disables a collider or assigns ownership.
The descriptor's body type and sensor flag remain defaults for the caller to set.
The local geometry struct is internal preparation data, **not** a registered
authored ECS component or serialized schema.

Preparation uses the guarded pose capture and full world-matrix basis, rather
than `WorldScale`'s best-fit decomposition of shear. It checks each normalized
axis against the shared quaternion's planar twist axes (relative tolerance 1e-5).
Signed scales preserve reflected offsets; primitive dimensions use absolute scale.
Z translation does not partition planar queries. Visual Z scale does not scale
the shape, but all three axes must be nonzero. Double intermediates avoid
spurious length overflow/underflow. Invalid geometry, nonfinite/overflowing data
and unrepresentable scaled dimensions fail before outputs are published.

Typed results distinguish invalid Transform, invalid parent, unsupported frame,
unsupported scale and invalid geometry. A zero/nonfinite local quaternion is
checked before Transform's composed rotation cache can normalize it to identity.
Tilt/shear is refused without flattening the render pose. Basis misalignment
from a reflected ancestor plus a rotated child is also explicitly unsupported:
that configuration needs a collider-local rotation adapter, which the current
single-primitive creation descriptor lacks. Root reflections and aligned nested
reflections are supported. No claim of general reflected-hierarchy support.

Nonuniform boxes are exact. Circles/capsules require uniform absolute XY scale
within the tolerance, using the larger scale for tiny float discrepancies;
ellipses and elliptical caps are not silently approximated. A capsule with zero
straight section is valid. Returning an error does not yet disable a live body:
the pending authored synchronizer must apply that policy and support recovery.
No provider/native, authored schema, managed API or D3c callback change was made.

## Verification

Linux x64 Debug/JIT. Evidence logs are in [collider-transform/](collider-transform/).

- All three primitives, four XY reflection combinations, negative Z scale and a
  +90-degree planar turn: live provider raycasts check the actual transformed
  offset/boundary. Overlaps, shape casts, debug lines and teardown pass for all
  twelve configurations. Transform local channels, scale and version are retained.
- Nonuniform reflected box dimensions, uniform curved primitives and zero-section
  capsule; nested planar parents, signed offsets checked against TransformPoint,
  teleports, moving parents and keep-world unparenting.
- Ten invalid-frame cases: child/parent tilt, shear, zero X/Z scale, singular
  parent, zero/NaN local quaternion, infinite scale and reflected/rotated ancestor
  misalignment. Typed errors, empty output pose/offset, unchanged source channels
  and recovery after restoring a valid frame. Null Transform is refused.
- Ten invalid-geometry cases: unknown shape, NaN offset, zero/negative dimensions,
  infinite radius, negative capsule section, scaled dimension/offset overflow,
  dimension underflow and world-center overflow.

Initial compiler diagnostics were incomplete explicit struct-constructor field
initializers ([first build](collider-transform/build-initial.txt)) and using Beef's
reserved `box` keyword as a fixture variable ([second build](collider-transform/build-second.txt)).
Both were corrected. The [first host run](collider-transform/scene-initial.txt)
found one invalid-frame failure; the [diagnostic run](collider-transform/scene-diagnostic.txt)
identified the zero local quaternion being normalized by Transform's cache. The
preparation helper now validates that source, with no generic Transform change.
[Diagnostic build](collider-transform/diagnostic-build.txt) retained.

| Command | Result/evidence |
|---|---|
| `git status --short`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registered branch and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](collider-transform/engine-build.txt) PASS; 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](collider-transform/scene-test.txt) PASS new collider-transform and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](collider-transform/baseline-headless.txt) PASS |
| After binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](collider-transform/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](collider-transform/exporter-build.txt) PASS; SDK selected through tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](collider-transform/export-packed.txt) PASS; [exact command](collider-transform/export-command.txt), [destination](collider-transform/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](collider-transform/packed-scene-test.txt) and [baseline](collider-transform/packed-baseline.txt) PASS |
| Gate assertions, tracked baseline/source preservation, ancestry, append-only roadmap, links and whitespace | [Verification](collider-transform/verification.txt) PASS |

Host/packed D1 retain y=0.4800, Ground contact, trigger Enter/Exit, ray/hierarchy,
Start once and Destroy. Existing warnings/refusal diagnostics remain. Actual
combined Rapier3D runtime gates SKIP (archive not linked). Existing project,
scene/prefab persistence gates pass; authored planar persistence remains absent.
Native/provider code unchanged; native sanitizer suites were not repeated.
Interactive editor, new loose export, NativeAOT, replay/networking and non-Linux
execution remain unverified. Full supported matrix remains at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, rollback/crash recovery/cleanup, emptied-cell
   deletion, failed restoration and termination/external-writer races, real asset
   completion, immediate preview invalidation/offline reassignment, global
   cross-cell/orphan handling, revision activation/transactional metadata,
   selected-engine/player compatibility and idempotent migrations.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers/body mapping, material assets/joints
   and scene/prefab/project persistence. Wire existing live controls and point
   actions into synchronization. Use this preparation helper there, disabling
   invalid colliders with diagnostics/recovery; finish reflected-ancestor basis
   support through collider-local rotation, compound mass/per-collider materials.
3. Persist Transform owner and install Scene capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, pre-solve hierarchy validation,
   freeze/diagnostics/recovery and late-edit handling. TransformData still has no
   owner policy; Scene still solves worlds separately. Complete follower listener,
   material/recontact/waking/recovery/action authority, including point actions,
   and Rapier3D support or explicit mixed-owner rejection. Surface CCD limits.
4. Managed component/query APIs, degree conversion, regenerated bindings, full
   authored-feature and both-body same-GameObject teleport/parent/off-plane/
   owner-transition/follower-joint host/player conformance, dimension-local
   contacts/queries, debug draw, teardown and errors. D3c callbacks stay separate.

Do not repeat completed geometry preparation, guarded pose adapters, live controls,
point actions or verified streaming fixes. Full binding generation precedes
Player compilation. D3b stays unchecked with identical wording; no other item started.

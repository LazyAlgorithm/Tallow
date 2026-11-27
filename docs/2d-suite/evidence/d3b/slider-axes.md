# D3b checkpoint: independent planar slider axes

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `5f0ce2d96b7de9db1224315c8cb769c2a30e9423`, the
[joint-controls checkpoint](joint-controls.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified. Read Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, D2 contract and previous
checkpoint, including [persistence prerequisites](atomic-scene-save.md).
No setup needed; source/compiler/Rapier worktrees remain intact.

## Change

`PhysicsWorld2D.CreateSliderJoint` accepts independent body-local anchors and axis
vectors. The additive native `tn_physics2d_slider` symbol derives each local frame
rotation with atan2; finite nonzero vectors of any magnitude are accepted, without
normalization overflow or underflow. Body rotations transform these frames into
world space. Signed travel is the world anchor separation projected onto A's
world axis; aligned frames constrain relative rotation. A different axis on B
supports differently rotated bodies without forcing them to the same world angle.
The existing ConfigureJoint limits and motors operate along the new joint frame.
No live axis editing is exposed. Existing CreateJoint retains its local +X default.

Zero/nonfinite axes, invalid anchors, nonboolean native collision flags, stale,
self or foreign bodies, and pairs without a dynamic body refuse with handle zero,
following existing joint creation conventions. Validation precedes insertion and
does not wake bodies or publish partial joints. The existing world owns teardown;
body removal invalidates its joints. Collision enable/exclusion remains per joint.
Builds without the provider expose a linkable symbol that returns zero.

This is internal provider/facade functionality. No authored Joint2D, ECS body
components, shared pose coordinator, serialized fields, managed public API or D3c
callbacks were added. No full D3b joint/feature conformance is claimed.

## Verification

Linux x64 Debug/JIT packed only, commands from suite root unless stated. Raw-log
trailing whitespace normalized. No compiler/runtime/test failures during this
checkpoint; existing unrelated warnings and expected diagnostic cases remain.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean checkpoint, intended registered branch and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native tests](slider-axes/native-test.txt) PASS; GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [Clang ASan/UBSan/leak tests](slider-axes/native-sanitize.txt) PASS; bridge instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](slider-axes/engine-build.txt) PASS; native/Beef/managed/language service, 731 regenerated bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](slider-axes/scene-test.txt) PASS; new slider-axes and all prior D3b/D3a gates |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](slider-axes/baseline-headless.txt) PASS; y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| After binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](slider-axes/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](slider-axes/exporter-build.txt) PASS; SDK selected with existing tools/dotnet_sdk.py |
| Engine-SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](slider-axes/export-packed.txt) PASS; [exact output](slider-axes/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](slider-axes/packed-scene-test.txt) PASS |
| In export: `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](slider-axes/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions, C11 header check, source/whitespace/link review, baseline fixture bytes and source dev fingerprint | [Verification](slider-axes/verification.txt) PASS |

Native coverage exercises horizontal, vertical, diagonal and reversed world axes,
independent rotated body frames, offset local anchors, positive/negative limits,
velocity and position motors after ConfigureJoint, extreme finite magnitudes
(including subnormals), invalid axes/anchors/flags, no wake or partial insertion,
collision enable/exclusion, foreign/stale/self handles and teardown. Real Beef
facade coverage checks differently rotated bodies with vertical world travel,
nonunit independent axes, signed limits/motors, preserved rotation, zero-axis
refusal, contact exclusion and body/joint teardown. Previous native and host
physics gates reran. Real Rapier3D engine runtime gates explicitly SKIP because
its archive is absent. Packed tests exercise the same Beef facade as the host.

## Exact remaining work

1. Finish [atomic-scene-save.md](atomic-scene-save.md)'s persistence gates before
   persisting owner semantics: transactional streamed-world saves across loaded,
   held and unloaded cells, Save As/stand-ins, failure propagation and in-memory
   rollback; project/export minimum-engine metadata and launcher/tool refusal;
   ordered shared migrations, interrupted-save and owner-field round trips.
2. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state and lifecycle beside 3D
   components on the same GameObject: registration/queries, enabled/structural
   changes, validation, mapping, filters/layers and persisted authoring settings.
   Wire tested limits/motors and independent slider axes into authored joints;
   public degree conversion and break forces remain unfinished.
3. Install Scene capture/prepare/solve/readback/final follower refresh/single
   PhysicsPoseCommit, owner policy/default/validation and effective follower types.
   Preserve authority on failure, acknowledge Transform versions, queue late and
   ancestor edits, and reset interpolation/rollback on ownership/motion changes.
   Scene still solves worlds separately; TransformData has no owner policy.
4. Finish listener validation/material policy, boundary-persistent recontact
   provenance, Rapier3D support or explicit mixed-owner rejection, provider-failure
   recovery, old/new follower endpoint waking/cache invalidation, and final
   contact/query refresh without another solve.
5. Actual same-GameObject dual-body tests for both owners, velocity-retaining
   teleports, parenting/reparenting, moving/singular/sheared ancestors, residual
   tilt/off-plane preservation, transitions and joints involving followers.
6. Map dimension-local contacts/queries to authored objects; common-pattern C#
   APIs, debug draw/diagnostics, bindings, complete authored-feature host tests,
   project/component/prefab persistence and standalone mixed-world delivery.
   D3c gameplay dispatch remains a separate item.

Interactive editor, full authored/mixed-owner conformance, owner/body/joint
persistence, loose export, NativeAOT, replay/networking, combined real Rapier3D
and non-Linux remain unverified. Single-file directory power-loss durability is
not established; unknown future scene minors remain refused. Full supported
build/execution matrix stays at D13a. D3b stays unchecked. No other item started.

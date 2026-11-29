# D3b checkpoint — planar effective-motion reset

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`e569f7d04102eec2689e0b0c5d0aa3958d8ce5ac`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, D2 contract and prior checkpoints.
Source worktrees were left intact. No setup needed.

**D3b remains incomplete and unchecked.** This finishes the planar motion reset
prerequisite called out in the previous [3D motion checkpoint](body-motion.md),
not the shared-pose coordinator. No authored component, Transform writer,
schedule, persistence schema or managed callback was added.

## Change and regression

`tn_physics2d_motion` now clears departing dynamic velocity before entering
position-based kinematic mode (Rapier ignores velocity setters in that mode),
restores it if the type change fails, clears arriving motion and accumulated
forces/torques, and replaces a kinematic target with the current pose. The same
body, collider, settings and joint handles survive. Same-type requests return
before mutation and retain velocity, sleep, force and pending target. Both the
native header and planar world contract document the semantics.

A new regression reproduced the old behavior: dynamic-to-kinematic returned
linear velocity 3 instead of 0; see [before fix](planar-motion/native-before.txt).
Native tests cover all initial body types through three repeated cycles,
cleared angular/linear and derived follower velocities, accumulated forces and
torque not returning on reactivation, abandoned targets, mass=2 impulse,
query identity/layer/CCD retention, no-op sleep/force/target preservation,
foreign/stale IDs, and a pre-existing hinge constraining its bob after carrier
transitions. Beef ABI tests independently exercise the three initial types,
cleared state, actual follower movement, mass retention and abandoned targets.
The existing provider suites also retain teleport-velocity tests.

## Commands and results

All final commands returned 0 on Linux x64. Raw logs have trailing whitespace
normalized. Initial failing regression is retained separately above.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean initial registered worktree and reviewed-baseline ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [GCC native/provider/stub](planar-motion/native-gcc.txt) PASS, warnings as errors |
| `python3 tools/test_physics2d_surface.py --sanitize` | [Clang ASan/UBSan/leak detection](planar-motion/native-sanitize.txt) PASS; provider archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full engine build](planar-motion/engine-build.txt) PASS; native/Beef/managed runtime/language service; 731 regenerated bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](planar-motion/scene-test.txt) PASS, including new planar transition ABI checks and prior D3b/D3a gates; deliberate Missing2D diagnostic |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](planar-motion/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](planar-motion/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](planar-motion/exporter-build.txt) PASS; selected SDK by importing existing `tools/dotnet_sdk.py` |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-planar-motion-kavqw26b/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](planar-motion/export-packed.txt) PASS |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](planar-motion/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](planar-motion/packed-baseline.txt) PASS |
| Source/staged diff review, whitespace checks, local Markdown links and full baseline fixture byte comparison | PASS |

No compiler/runtime fixes were needed after the regression fix. Existing build
warnings remain. Removed only the launcher's generated local engine-path line;
all tracked baseline fixture bytes match HEAD. Source dev remains dirty at the
reviewed pin, ahead 4; tracked binary diff SHA-256 remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
No source/compiler/Rapier checkout was written. Commit ID is in the Desktop roadmap.

## Exact remaining work

Resume the [previous checkpoint's remaining-work list](body-motion.md#exact-remaining-work),
with its planar reset prerequisite now implemented. Specifically:

1. Add dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime
   lifecycle, validation, authored object/body mapping and project-layer support.
2. Persist Transform ownership with D2 scene/prefab version/migration gates;
   split 3D prepare/solve/readback and prove Jolt post-solve contact/query refresh
   without integration (Step(0) is insufficient). Install one shared pose commit,
   never transfer authority on backend failure, and refresh effective followers.
3. Integrate tick-boundary transitions, targets, interpolation/rollback reset,
   teleport velocity retention, parent validity/edit queuing and same-GameObject
   dual-body tests for both owners, parenting, singular/sheared parents and
   off-plane preservation. Motion changes across replay snapshots remain unproven.
4. Capture ECS contacts after final refresh, map body IDs to authored objects,
   add managed components/actions/queries, diagnostics/debug drawing and regenerate
   bindings. D3c gameplay callback dispatch remains a separate checklist item.
5. Test scene/prefab/project persistence, migration/error paths, full authored
   feature conformance, mixed-world dimension-local contacts/queries and player.

Full supported builds/runtimes remain pending at D13a. No interactive editor,
loose export, NativeAOT, networking/replay, combined-Rapier3D engine runtime or
non-Linux claim. Native provider archives are uninstrumented under sanitizers.
No other checklist item started.

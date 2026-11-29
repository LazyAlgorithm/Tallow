# D3b checkpoint — effective 3D body motion

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`1f3c5fa3dc2fee2ece6edfed3d3502e2a7e766fa`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and prior
D3b checkpoints. No setup or source-worktree edits were needed.

**D3b remains incomplete and unchecked.** This is a prerequisite for the D2
effective-follower coordinator, which is not installed. No 2D authoring,
Transform owner policy, shared pose writer, serialization or D3c dispatch was
added. Existing 3D facade scheduling and authored Rigidbody selections remain
unchanged. The normal suite build still links Jolt + Rapier2D + the Rapier3D
stub; separate native tests exercise the real Rapier3D bridge.

## Implementation and coverage

- `PhysicsBackendWorld.SetBodyMotion` validates tracked handles and motion
  selections, returns typed errors and updates effective motion tracking only
  after success. Real transitions update static/moving/debris collision classes
  while preserving project layer and world group. Same-type calls preserve
  velocities and sleeping state. This API is internal, with no managed additions.
- Jolt convex static bodies allocate motion properties so they can become
  followers without new IDs/shapes/joints. Mass overrides and miniature-world
  mass rescaling are retained for initially static and kinematic bodies too.
  Static-only shapes refuse movement rather than reaching a Jolt assertion.
  BodyInterface performs activation/deactivation; motion resets clear departing
  velocity, force and torque, including derived follower velocities on return.
- Rapier3D retains mass overrides on initially static/kinematic colliders,
  changes body type, clears force/torque and cached impact velocities, resets
  kinematic targets and refreshes query bookkeeping. Dynamic velocities must be
  cleared before entering position-based kinematic mode because that mode
  ignores velocity setters. Failed type changes restore the departing velocity.
  The absent-provider stub implements the added symbol and returns failure.
- Beef host gate covers repeated transitions starting from all three types at
  length scales 1 and 0.01, mass=2 impulse response, gravity, kinematic movement,
  static holds, same-type sleep/velocity preservation, layer/group/debris
  preservation, invalid and destroyed IDs, Clear, force/torque and pending-target
  clearing, original query handles and an existing ball joint following the
  carrier after switching to kinematic and back. Jolt targets must be submitted
  every tick, including holds; MoveKinematic sets velocity for one interval.
- Native Jolt tests cover null world, invalid/stale IDs and invalid motion,
  static-only triangle-mesh rejection without shape/type mutation, and teardown.
  Native Rapier3D tests cover original static/kinematic/dynamic mass retention,
  repeated effective changes, same-type velocity, force/torque/target clearing,
  invalid calls and teardown. Stub tests call the new ABI directly.

## Commands and results

Final commands returned 0. Raw logs have trailing whitespace normalized.

| Command from suite root | Evidence/result |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](body-motion/engine-build.txt) PASS; native/Beef/managed runtime/language service, 731 regenerated bindings at ABI `7d53a43cda9c2060`, no tracked generated API change |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final launcher build](body-motion/beef-build.txt) PASS, including joint gate |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gate](body-motion/scene-test.txt): body-motion, prior pose/contact/provider/event gates and D3a PASS; intentional missing-provider diagnostic |
| Same launcher/project `--headless --frames 9000` | [D1 fixture](body-motion/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| `python3 tools/test_physics_motion.py --rapier-archive /home/zerker24/GitWorktrees/tallow-dev/third_party/rapier/prebuilt/linux-x86_64/librapier3d_ffi.a` | [GCC](body-motion/native-gcc.txt) PASS; Jolt, real Rapier3D and stub; warnings as errors except pre-existing unused parameters in unrelated Rapier functions |
| Same runner/explicit archive with `--sanitize` | [Clang](body-motion/native-sanitize.txt) ASan/UBSan/leak detection PASS; provider archives uninstrumented |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](body-motion/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](body-motion/exporter-build.txt) PASS; SDK selected by importing existing `tools/dotnet_sdk.py` |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-motion-ab46pen2/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](body-motion/export-packed.txt) PASS |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gate](body-motion/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 fixture](body-motion/packed-baseline.txt) PASS |
| `python3 -m py_compile tools/test_physics_motion.py`; C11 stub syntax check; local Markdown links; source/staged diff review and whitespace checks; baseline ancestry/fixture-byte comparison | PASS |

The real Rapier3D archive was **read only** from the existing dev checkout;
SHA-256 `1fff74ed28fb8ded1f71f366eb65b0e354c442337a3f98e76a17efc8ac0e1f02`.
It was not installed into the suite or distributed in the exported player.
The runner requires an explicit archive path and checks its runtime ABI.
Jolt's standalone sanitizer fixture supplies an assertion-failing shim for an
unrelated soft-query callback retained by ASan globals; that path is not used.

During development: fixed Beef short-circuit output-variable scope; separated
same-type velocity and sleeping checks because Jolt deactivation zeroes velocity;
fixed the actual Rapier position-based setter issue above; held the joint carrier
with a target every tick instead of inadvertently leaving a kinematic velocity.
Initial native strict builds found pre-existing Rapier unused parameters; the
runner suppresses only that warning. Initial sanitizer link retained an unused
soft callback; the explicit fail-if-called fixture shim resolves it. All final
gates above pass. [Initial host diagnostic](body-motion/scene-test-initial.txt)
records the corrected sleep-test assumption, not a remaining engine failure.

## Exact remaining work

1. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime state,
   registration, enabled/disabled/structural lifecycle, authored GameObject/body
   mapping, collider validity and project-layer integration on mixed entities.
2. Persist shared Transform owner policy with the D2 scene/prefab format gate.
   Split 3D prepare/solve/readback and implement a proven post-solve follower
   contact/query refresh without another integration. Step(0) is insufficient
   in pinned Jolt. Reuse this motion API and the previous pose resolver/math
   from one scheduled pose commit. No provider failure may transfer authority.
3. Integrate transitions, target every tick, interpolation reset, teleport
   velocity retention and parent validity/edit queuing. Explicitly invalidate
   rollback history when effective types change: restoring snapshots across
   transitions is not defined or tested here. The planar SetMotion primitive
   still has its original low-level semantics; coordinator transition handling
   must clear its velocities/forces/targets too. Test real bodies on the same
   GameObject under both owner directions, teleports, reparenting, moving,
   singular/sheared parents and off-plane pose preservation.
4. Place ECS contact capture after the final refresh and map IDs to authored
   objects. Add managed component/action/query APIs using shared patterns,
   degree conversion, generated bindings, diagnostics and engine/editor debug
   drawing. D3c callback dispatch remains separate and was not started.
5. Add schema/owner/body/joint/reference persistence and scene/prefab/project
   reload, migration gates, authored feature conformance, dimension-local
   contacts/queries in mixed scenes and standalone tests of those components.

No full D3b completion, interactive editor, loose export, NativeAOT, networking,
cross-transition replay, combined Rapier3D/Rapier2D engine runtime, or non-Linux
claim. Full supported build/runtime matrix remains pending at D13a. No next
item started. Prior verified contact and pose-math checkpoints remain reusable.

Source preservation: dev remains dirty `dev` ahead 4 at the reviewed pin;
tracked binary-diff SHA-256 remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
No source/compiler worktrees were written. Only the launcher's generated local
engine-path line was removed from the baseline project after testing; fixture
bytes match HEAD. Local checkpoint commit ID is recorded in the Desktop roadmap.

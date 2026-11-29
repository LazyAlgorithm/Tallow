# D3b checkpoint — provider surface only

2026-11-26, Linux x64, `feature/2d-suite` in the registered suite worktree.
Started clean at `75261a62333192e94dc762bfd578715847972500`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source `tallow-dev/AGENTS.md`, suite `ARCHITECTURE.md`, accepted D2
contract and D3a source/evidence before edits. No setup was necessary.

**D3b is incomplete and must remain unchecked.** This checkpoint implements
and verifies additional provider primitives. It does not implement the ECS
body/collider/joint authoring surface or the accepted shared-pose contract.
There is no claim that a GameObject can yet author both physics dimensions.
No other checklist item was started.

Follow-up from `ed124f2562255b501c59448bc8d27abe1a130ab4`:
[ordered pair-event checkpoint](pair-events.md) adds solver/refresh transitions
without losing swept pairs. The ECS, ownership, managed and persistence gates
below remain open; this is still not a D3b completion record.

The subsequent [ECS contact-state checkpoint](contact-state.md) implements
dimension-specific transient pair/transition entities and endpoint/event
reconciliation in the scene's existing Flecs world. Rigidbody2D/Collider2D/joint
authoring, pose ownership, managed APIs and component persistence remain open.

The [shared pose mathematics checkpoint](pose-math.md) adds internal typed
owner resolution and D2 quaternion capture/merge primitives with host and packed
player tests. It does not install the single-writer/follower coordinator or
expose/persist a Transform owner policy. The remaining integration gates below
are unchanged; reuse these verified primitives when implementing them.

## Changes and executed gates

The subsequent [effective 3D body-motion checkpoint](body-motion.md) implements
the missing motion-transition primitive in Jolt and Rapier3D, including typed
errors, retained mass/handles/joints and cleared transition state. Post-solve
contact refresh and the shared-pose coordinator remain missing; this narrows
item 2 below rather than completing the ownership gate. Resume from that
checkpoint's remaining-work list, reusing the prior contacts and pose math.

`PhysicsWorld2D.bf` and its Rapier adapter now expose the following through an
additive native ABI. Existing D3a calls remain available. Configuration structs
and output buffers use fixed-layout, dimension-specific values; no Rapier type
or pointer escapes the provider. Angles here are **backend radians**; the D2
public component degrees convention still needs its managed/component adapter.

| Provider feature | Executed assertion |
|---|---|
| Gravity and stepping | Per-world gravity; scaled falling velocity; fixed dt; invalid dt rejection; original 240-step fall/trigger fixture |
| Body types | Static/kinematic/dynamic changes, target movement, force/velocity/sleep rejection on nondynamic bodies, late mutation followed by safe query refresh and integration |
| State and forces | Mass-dependent impulse, scalar spin, torque/angular impulse, force and torque cleared after one tick, linear damping, rotation lock, teleport retains velocity |
| Sleep | Explicit sleep/wake, impulse wakes, automatic sleeping and allowSleep=false |
| CCD | Enabled status from actual native body, fast circle stops at a thin wall; discrete case also stops due to this pin's speculative contacts (no claimed discrete tunneling) |
| Filters and layers | Two-sided collision groups; ray/shape queries filter membership independently of physical collision mask, including collision mask zero; explicit sensor opt-in and same-world exclusion |
| Contacts/triggers | Typed endpoint contact and sensor buffers; geometric point/normal/impulse storage; world-scoped IDs; original one enter/exit trigger traversal |
| Queries | Detailed ray point/normal/distance, box/circle/capsule overlaps and closest casts, offsets, buffer sizing, invalid directions/shapes/exclusions |
| Materials/shapes | Total collider mass, friction slows box slide, restitution changes rebound; box/circle/capsule creation |
| Joints | Fixed, hinge, X slider, rope and spring; local anchors, observed constraints, foreign/stale ID rejection, explicit removal and automatic teardown when a body is removed |
| Debug | Planar shape line extraction, finite endpoints and truncated buffers; caller owns color and presentation Z; no editor rendering claim |
| Errors and lifetime | Invalid parameters fail; getters initialize failed outputs; deleted and cross-world IDs fail; no-provider stub links every symbol; 100 independent world pairs dispose under sanitizers |
| Beef ABI | Actual provider calls from `Physics2DTest.ProviderSurface` exercise settings, scalar angular velocity, body status, target, ray, overlap/contact/debug buffers, joint and body teardown |

Native tests are `tests/physics2d/{native,surface,stub}.cpp`; repeat them with
`tools/test_physics2d_surface.py`. The runner prints exact compiler/run commands,
uses existing pinned provider artifacts, and never modifies upstream sources.

## Commands and results

Final commands below returned exit 0. Host/toolchain and provider archive are
the same as D3a; no new provider/source build or platform support claim.

| Command (suite root) | Result/evidence |
|---|---|
| `git status --short --branch`; `git rev-parse HEAD`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Correct clean initial branch, registered worktree and ancestry |
| `python3 tools/test_physics2d_surface.py --sanitize` | [native-sanitize.txt](native-sanitize.txt): original 100-world test, expanded provider test and stub pass with Clang ASan/UBSan/leak detection. Rust archive remains uninstrumented. |
| `python3 tools/test_physics2d_surface.py` | [native-gcc.txt](native-gcc.txt): same three fixtures pass with GCC and warnings as errors |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [engine-build.txt](engine-build.txt): native, Beef, reflected manifest/binding regeneration/relink, managed runtime and language service pass. Existing shaders reused. No new C# exposed methods; regeneration produces no tracked binding diff. |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [scene-test.txt](scene-test.txt): expanded Beef ABI checks and D3a world/scene conformance pass. Intentional missing-provider diagnostic. This is not a full D3b RESULT PASS. |
| Same launcher/project with `--headless --frames 9000` | [baseline-headless.txt](baseline-headless.txt): unchanged D1 3D fixture PASS, Start once, trigger enter/exit, Ground contact, y=0.4800, ray/hierarchy true, Destroy |
| `python3 -m py_compile tools/test_physics2d_surface.py`; `git diff --check`; staged diff/whitespace review | Passed |

During development: corrected the unavailable `R2_COLLISION_TYPES_ALL` macro
to the pinned pair bits; corrected rotation lock from joint-axis indexing to
Rapier's Z locked-axis mask; used explicit locals for Beef short-circuit output
variables; accepted `R2_BUFFER_TOO_SMALL` for a deliberately truncated debug
buffer. Each issue was diagnosed and fixed directly, within the per-error fix
limit. The first CCD assertion incorrectly expected the discrete test to tunnel;
measured positions are both -0.0699999. The final test checks the actual CCD
flag and collision outcome and explicitly records the speculative-contact limit.
Code review added a regression for querying colliders with physical mask zero.

## Remaining blockers to completing D3b

The following are missing implementation and conformance gates, not unavailable
user approvals or claims of an upstream impossibility:

1. Dedicated ECS `Rigidbody2D`/`Collider2D`/joint configuration and transient
   state on the same GameObject/entity as 3D components, enabled/disabled and
   structural lifecycle, component lookup/query and Inspector diagnostics.
2. D2 shared Transform owner policy, split 3D prepare/solve/readback, effective
   followers and one shared pose commit, ownership transitions, teleport and
   parenting/off-plane preservation tests. Source evidence:
   `PhysicsWorld.Step` still directly calls `SetPositionAndRotation`;
   `TransformData` has no `physicsPoseOwner`; `Scene.Tick.Physics` still calls
   each world's Step separately. The 3D backend contract currently has neither
   a motion-change nor a post-solve contact-refresh primitive. Jolt's
   `PhysicsSystem::Update` at the pinned dependency's lines 180–205 skips
   collision detection for dt <= 0; simply calling a second Step(0) cannot
   satisfy the D2 refresh contract. Implement provider support or a proven
   equivalent refresh without a second integration before claiming mixed ownership.
3. Final pose-coordinator placement and GameObject/body mapping for typed ECS
   contact lifecycle state. The original `Contacts` buffer is
   **current endpoint** state only; the follow-up `PairEvents` buffer now retains
   ordered solver/refresh transitions, including swept sensors. Its provider
   conformance passes. The contact-state checkpoint now merges both streams
   into ECS Enter/Stay/Exit records, including transient swept pairs, endpoint
   deduplication and teardown. Same-GameObject authoring/lifetime conformance
   and placement after the still-missing shared-pose follower orchestration
   remain unimplemented.
   Gameplay callback dispatch remains the separate D3c item and was not started.
4. Shared C# component/action/query patterns, degrees conversion and generated
   API additions; project-layer-table integration; complete component-level
   validation/error reporting and debug rendering in the engine/editor.
5. D2 scene/prefab schema gates, component/owner serialization, references,
   project persistence, scene/prefab reload and exported player conformance.
   The existing provider-setting round-trip passes D3a; it does not cover new
   body/joint settings persistence.
6. Actual mixed GameObject conformance for both worlds, dimension-local contacts
   and queries and full host coverage for every listed feature. No full D3b
   managed, same-entity pose, interactive editor or export gate is claimed.

Full supported build/export/runtime matrix remains at D13a, which stays open.
Only Linux x64 was built/run here; no new Windows/macOS/web/mobile, combined
Rapier3D archive, NativeAOT, networking/replay or determinism claim.

Source preservation: `tallow-dev` remains dirty `dev`, ahead 4, at the reviewed
pin. Its tracked binary diff SHA-256 is still
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`, matching
D1/D3a. Rapier and compiler source worktrees were not written. Launcher's local
`engine` line was removed from the baseline project file after the runs; all
tracked baseline fixture bytes match HEAD. Verified changes are committed
locally as a provider checkpoint; the Desktop roadmap records its commit ID.

The [planar effective-motion reset checkpoint](planar-motion.md) implements the
remaining planar transition reset prerequisite. Resume its exact remaining-work
list; the single-writer coordinator and authored surface are still unfinished.

The [3D step-phase checkpoint](step-phases.md) separates facade preparation,
solve, readback and optional legacy publication. Resume that checkpoint for the
latest remaining work; Jolt follower contact refresh and the coordinator remain
unimplemented.

The [Jolt endpoint contact probe checkpoint](contact-probe.md) proves current-pose
rigid pair geometry without integration, listener calls or solver-cache changes.
It does not yet merge swept events, replace legacy contact state, refresh the
solver cache or install follower coordination. Resume its exact remaining-work
list with the prior step phases, effective-motion and pose math primitives.

The [native rigid membership checkpoint](native-rigid-membership.md) extends the
geometric reconciler to all broad-phase Jolt rigid bodies, including bodies
created by native extensions. Resume its exact remaining-work list; listener
semantics, activation, authored 2D components and the shared coordinator remain
unimplemented.

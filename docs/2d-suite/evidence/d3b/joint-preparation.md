# D3b checkpoint: prepare authored planar joints

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `47c5b7a6d4dd89962bec094f84ca579485eb7352`; reviewed-pin
ancestry verified. Read Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md,
accepted D2 contract, [body preparation](body-preparation.md) and
[source changes](source-changes.md). Source worktrees unchanged.

## Change and boundary

`PhysicsJointPreparation2D.Prepare` converts authored joint configuration into
complete transient provider inputs. It reuses configuration validation and the
full planar collider frame adapter for parent, tilt/shear, signed scale and
anchor validation. Each endpoint's anchor uses its own full world basis, then
converts into that body's local planar frame. Fixed frame directions (authored
degrees) and slider axes transform independently through those signed bases;
reflected ancestors must not be flattened to a shared axis. Direction
normalization uses double intermediates. Hinge limits, position and velocity
convert degrees to radians; spring/rope length and slider coordinates stay in
world metres. Motor stiffness, damping and force/torque caps retain provider
units. Preparation never rescales saved values in place.

Output includes joint kind, both frames/axes, distance/spring settings, contact
policy and limits/motor controls. All output clears on failure, including a
second-endpoint failure after a valid first endpoint. Existing typed errors and
enum ordinals are unchanged. No schema, provider/native, managed API or Scene
scheduler changes. Binding regeneration produces the unchanged public API/ABI.

This helper does not resolve connectedTo, validate scoped assignments, decide
whether endpoints are enabled/authoritative, create a joint, apply controls,
publish ECS state or write Transform. The future synchronizer must resolve live
endpoints in the same scene/run, reject self/stale assignments, check effective
motion/follower limitations, dispatch fixed/slider to their dedicated provider
entry points and other kinds to CreateJoint, configure hinge/slider controls
before publication, and destroy partial creations on failure. Preserve complete
assignment references for teardown; body destruction automatically retires its
joints. Handles continue reporting SynchronizationPending. Tests deliberately
consume prepared inputs manually in isolated worlds, not through a new Scene
runtime system. Automatic authored joint simulation remains unfinished.

## Verification

Linux x64 Debug/JIT. Raw evidence: [joint-preparation/](joint-preparation/).

The new host/player gate checks every prepared field for all five joint kinds.
Independent TransformPoint and world-direction assertions cover nonuniform,
negative and rotated ancestor scales and separate endpoint frames, without any
pose/version or membership writes. A real scene round trip supplies the joint
settings/reference for provider consumption. Actual solves check fixed relative
pose under impulse with scaled independent anchors, a degree-authored hinge
motor reaching a radian limit, and a slider using independent axes and world
metre travel. All five kinds create, solve and retire on body teardown; existing
native spring/rope conformance remains active. Rope/spring physical response is
not newly exhaustively characterized here.

Typed failures cover unsupported schema, invalid anchors/axes/controls,
singular Transform, tilted second endpoint, overflowing scaled second anchor,
unsupported spring motor, singular parent and missing endpoint. Each invalid
case follows valid preparation and verifies complete output clearing; subsequent
valid attempts recover. Existing body/configuration/contact/facade/provider and
persistence gates remain active.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](joint-preparation/engine-build.txt) PASS; 731 bindings, ABI `7d53a43cda9c2060`, unchanged generated API |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](joint-preparation/scene-test.txt) PASS, new joint-preparation and all prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](joint-preparation/baseline-headless.txt) PASS |
| After generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](joint-preparation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](joint-preparation/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, fresh packed Linux Debug/JIT output | [Export](joint-preparation/export-packed.txt) PASS; [exact command](joint-preparation/export-command.txt), [output path](joint-preparation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-preparation/packed-scene-test.txt) and [baseline](joint-preparation/packed-baseline.txt) PASS |
| Corresponding prior gates, baseline/source preservation, ancestry, links, whitespace and roadmap invariants | [Verification](joint-preparation/verification.txt) PASS |

No compiler/runtime fixes needed. Existing unrelated warnings and intentional
refusal diagnostics remain. Native/sanitizer suites not repeated (native
unchanged). Actual Rapier3D tests SKIP (archive not linked). No interactive editor,
managed authoring, new loose export, NativeAOT, replay/networking, non-Linux or
automatic authored simulation persistence pass claimed. Full matrix stays D13a.

## Exact remaining work

1. Resume [source changes](source-changes.md#exact-remaining-work) for whole-world
   immutable staging/publication/rollback/crash recovery/cleanup and external
   writer races; actual asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; minimum-revision activation,
   transactional metadata, selected-engine/player compatibility and ordered
   idempotent migrations.
2. Consume prepared body inputs in dedicated ECS runtime state/common lifecycle
   and scheduling. Resolve enabled/owner/effective motion, create/apply combine
   rules/bind transactionally, retain full assignment references for teardown,
   apply live edits/actions and diagnostics/recovery. Handle missing providers,
   enable/disable/removal, compounds/per-collider identity/material/mass and
   removal-before-first-contact-capture history. SynchronizationPending must
   remain until the actual synchronizer is installed.
3. Consume prepared joints as described above: resolve scoped live endpoints,
   effective motion/follower diagnostics, dispatch creation and controls
   transactionally, support live changes, teardown and recovery. Do not repeat
   the now verified input mapping, independent frames/axes or degree conversion.
4. Persist Transform owner; install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action authority. Use
   facade SetStepMotion/history invalidation/exact commit acknowledgement;
   capture Contacts2D after final refresh then prune Bodies2D. Rapier3D support
   or explicit mixed-owner rejection remains.
5. Managed component/query APIs, regenerated bindings and complete authored
   feature and both-body teleport/parent/off-plane/owner-transition/follower-joint/
   debug/error host/player conformance, working simulation project persistence
   and CCD limits. Full generation precedes Player compilation.

Do not repeat completed joint/body preparation, authored configuration/reflection/
reference, contact validation/assignment/reference, facade, geometry/query or live
control work. D3b stays unchecked with identical wording. No other item started.
Commit ID is recorded in the Desktop roadmap.

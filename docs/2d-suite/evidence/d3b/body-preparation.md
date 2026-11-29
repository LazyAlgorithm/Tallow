# D3b checkpoint: prepare authored planar bodies

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `f940f79092ad011ecaa1d7ad6a29a8e78a10f5f7`, with reviewed-pin
ancestry verified. Read the Desktop roadmap, source AGENTS.md, suite
ARCHITECTURE.md, accepted D2 contract and [authored-data checkpoint](authored-data.md).
Source worktrees unchanged.

## Change and boundary

`PhysicsBodyPreparation2D.Prepare` connects the persistent Rigidbody2D/Collider2D
settings to the existing full planar collider geometry adapter. Its transient
output contains the body descriptor, all configured creation settings, signed
collider offset/local rotation and both independent material combine rules.
It validates both configurations before inspecting geometry and publishes the
complete output only on success. Typed errors distinguish invalid settings,
Transform/parent, unsupported frame/scale and invalid scaled geometry. Failure
clears previously prepared inputs. Existing error enum ordinals are retained.

The adapter preserves saved motion, material rules, all unsigned filter bits,
signed gravity, mass, damping, sleep policy, CCD and rotation lock. It neither
resolves enabled/owner policy nor creates/binds bodies, mutates settings, writes
Transform, checks provider availability or changes Scene scheduling. The pending
synchronizer must select effective follower motion separately. It must apply
both combine rules after configured creation and before publishing the body,
handle failures and retain assignment references for owned teardown. The provider
creation settings currently omit combine rules; the prepared output retains
them explicitly rather than substituting creation defaults.

Valid component SimulationStatus remains SynchronizationPending. This checkpoint
does not claim automatic runtime synchronization or working project persistence
of authored simulations. Tests explicitly instantiate provider bodies from the
prepared settings after a real scene round trip; there is no new Scene body loop.
No schema, native/provider, managed API or D3c dispatch change.

## Verification

Linux x64 Debug/JIT. Raw evidence: [body-preparation/](body-preparation/).

The new host/player gate loads a saved scene with both body types on one entity,
then prepares all three primitive shapes and saved motion types under a rotated,
reflected ancestor. Real queries verify scaled geometry, signed offset, nonzero
collider-local angle, high membership with zero physical mask, and trigger
classification. Actual provider solves verify mass/impulse response, sleep
refusal, signed gravity and rotation lock. Every nondefault settings field and
both material rules are independently asserted. Bodies are destroyed and stale
IDs rejected. Neither preparation nor these isolated solves registers scene
body assignments, changes the 3D body settings or writes any shared pose channel.

Fault cases reuse previously valid output and reject unsupported body/collider
schema, invalid mass/material, singular Transform/parent, tilt, nonuniform curved
scale, overflowing offset and null Transform. Valid retries recover without
retaining a partial descriptor. Existing geometry/contact/provider tests remain
active; native code and its previously verified sanitizer fixtures are unchanged.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended branch, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](body-preparation/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](body-preparation/scene-test.txt) PASS, new body-preparation and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](body-preparation/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](body-preparation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](body-preparation/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, fresh packed Linux Debug/JIT output | [Export](body-preparation/export-packed.txt) PASS; [exact command](body-preparation/export-command.txt), [output path](body-preparation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](body-preparation/packed-scene-test.txt) and [baseline](body-preparation/packed-baseline.txt) PASS |
| Corresponding prior gates, baseline/source preservation, ancestry, evidence links, whitespace and roadmap invariants | [Verification](body-preparation/verification.txt) PASS |

Initial launcher invocation omitted `--project`; it refused startup without
finding a project. [Diagnostic](body-preparation/launcher-arguments.txt) retained;
the corrected command above passed. No build/compiler/runtime fixes needed.
Existing unrelated warnings and deliberate refusal diagnostics remain.
Actual Rapier3D tests SKIP (archive not linked). No interactive Inspector,
managed authoring, new loose export, NativeAOT, replay/networking, non-Linux or
authored automatic simulation persistence pass is claimed. Full matrix stays D13a.

## Exact remaining work

1. Resume [source-changes.md](source-changes.md#exact-remaining-work) whole-world
   immutable staging/publication/rollback/crash recovery/cleanup and external
   writer races; asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional
   metadata, selected-engine compatibility and ordered/idempotent migrations.
2. Consume prepared body inputs in dedicated ECS runtime state and shared
   lifecycle/scheduling. Resolve enabled/owner/effective motion, create/apply
   combine rules/bind transactionally, retain full assignment references for
   owned teardown, apply live edits/actions and diagnostics/recovery. Handle
   missing providers, enable/disable/removal, compounds/per-collider identity/
   material/mass and removal-before-first-contact-capture history. Do not replace
   SynchronizationPending until the actual synchronizer is installed.
3. Joint preparation/creation, independent frames/axes, degree conversion and
   follower diagnostics. Persist Transform owner; install guarded capture/
   prepare/solve/readback/follower-refresh/single-commit coordination, parenting/
   freeze/recovery/late edits and follower listener/material/recontact/waking/
   action authority. Use facade SetStepMotion/history invalidation/exact commit
   acknowledgement; capture Contacts2D after final refresh then prune Bodies2D.
   Rapier3D support or explicit mixed-owner rejection remains.
4. Managed component/query APIs, regenerated bindings and complete authored-feature
   and both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/
   error host/player conformance, working simulation project persistence and CCD
   limits. Full generation precedes Player compilation.

Do not repeat completed body preparation, authored configuration/reflection/
reference round trips, contact validation/assignment/reference, facade, geometry/
query or live-control work. D3b stays unchecked with identical wording. No other
item started. Commit ID is recorded in the Desktop roadmap.

# D3b checkpoint: transactional body creation and assignment

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `df08ccedb9fafb96034794c2bb496de30f3efbb3`; verified
reviewed-pin ancestry. Read the Desktop roadmap, source AGENTS.md, suite
ARCHITECTURE.md, accepted D2 contract, [joint creation](joint-creation.md) and
[source changes](source-changes.md). Source worktrees remain intact.

## Change and boundary

`PhysicsBodyCreation2D.Create` consumes prepared provider inputs, a scene/object
and an explicit effective motion choice. It refuses unavailable worlds, deferred
ECS mutation, null/foreign/destroyed objects, invalid object links, duplicate
object assignments and invalid effective motion before creating a body. It copies
the descriptor to apply effective motion without changing saved dynamic selection.
It applies friction and restitution combine rules before publishing through
Bodies2D. Success returns a complete scene/run/assignment reference for the
caller's ownership records and exact teardown.

Configuration or binding failure destroys the partial body and clears outputs.
RollbackFailed instead returns an unbound recovery body ID; the caller must retain
its owning scene/world/run and recover it, never publish it as an active authored
body. Provider refusal reports ProviderFailure without guessing a native cause.
Real post-creation configuration rollback is covered. Binding-failure and
rollback-destruction-failure injection are not covered; no injectable provider
seam was added. A successful assignment does not transfer ownership to Bodies2D,
which remains a borrowed registry.

This is a transaction helper, not automatic authored synchronization. It does
not resolve enabled/owner policy, retain an ownership collection, synchronize
edits, dispose bodies on component removal or commit Transform. Component
SimulationStatus remains SynchronizationPending. Scene still solves worlds
separately. Native/provider/schema/managed APIs and D3c dispatch are unchanged.

## Verification

Linux x64 Debug/JIT only; raw evidence: [body-creation/](body-creation/).

New host/player tests reject null/stopped scenes, null/foreign/queued-destroyed
objects, deferred publication and invalid effective motion. Invalid mass refuses
creation. Invalid first and second combine rules exercise partial creation
rollback: no ECS assignment or queryable body remains, and a valid retry works.
All three effective motion types bind to the original mixed GameObject/entity;
saved Dynamic settings remain unchanged. Duplicate creation preserves the old
assignment and clears outputs. Scoped resolution refuses another scene. The
created body's mass yields the expected impulse velocity; nondynamic bodies
reject impulses. Exact caller teardown removes each assignment. Stop/start
retires retained references and permits fresh creation.

Independent numerical tests verify Maximum friction (slide velocity 2.4 m/s
from 4 m/s over 0.2 s at gravity 10) and Multiply restitution (0.8 m/s rebound
from a 5 m/s impact, coefficients 0.2 and 0.8). These exercise actual material
behavior through the helper rather than resetting the rules after publication.
Shared Transform version/XYZ and the real 3D body's membership stay unchanged.
This is not a complete owner or authored simulation persistence test.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean worktree, branch/registration/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial build](body-creation/build-initial.txt) caught a test output-variable declaration error; fixed by declaring Entity before the assertion. [Final build](body-creation/engine-build.txt) PASS; 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060`/generated API |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](body-creation/scene-test.txt) PASS including body-creation and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](body-creation/baseline-headless.txt) PASS including y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](body-creation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](body-creation/exporter-build.txt) PASS; SDK environment from tools/dotnet_sdk.py |
| Engine SDK exporter, fresh isolated copy of every tracked baseline file, Linux Debug/JIT packed output | [Export](body-creation/export-packed.txt) PASS; [exact command](body-creation/export-command.txt), [output path](body-creation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](body-creation/packed-scene-test.txt) and [baseline](body-creation/packed-baseline.txt) PASS |
| Explicit corresponding gates, every tracked baseline byte, source preservation, generated API, ancestry, links and whitespace | [Verification](body-creation/verification.txt) PASS |

Existing warnings and expected refusal diagnostics remain. Native/sanitizer
suites not repeated (native unchanged). Actual Rapier3D gates SKIP (archive not
linked). No interactive editor, managed authoring, new loose export, NativeAOT,
replay/networking, non-Linux, automatic authored simulation persistence or full
mixed-owner conformance claimed. Full supported matrix remains D13a.

## Exact remaining work

1. Continue [source changes](source-changes.md#exact-remaining-work): whole-world
   immutable staging/publication/rollback/crash recovery/cleanup and external
   writer races; actual asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional project
   metadata, selected-engine/player compatibility and ordered idempotent migrations.
2. Consume prepared bodies and the new creation transaction in dedicated runtime
   ECS/common lifecycle/scheduling. Resolve enabled/owner/effective motion; retain
   full successful assignments and owning scene/world/run for teardown; recover
   partial rollback failures. Apply live edits/actions and diagnostics/recovery;
   handle removal, disable/reenable and stop/restart. Compounds/per-collider
   identity/material/mass and removal-before-first-contact-capture history remain.
   Do not repeat the verified creation/combine/binding transaction.
3. Wire verified joint creation into authored ObjectRef lookup, enabled/owner/
   follower policy, owned runtime state/publication, partial rollback recovery,
   live edits, endpoint replacement/removal and lifecycle teardown.
4. Persist Transform owner; install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action authority. Use
   facade SetStepMotion/history invalidation/exact commit acknowledgement; capture
   Contacts2D after final refresh then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains.
5. Managed component/query APIs and regenerated bindings; complete authored-feature,
   both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/error
   host/player conformance, working simulation project persistence and CCD limits.
   Full generation precedes Player compilation. Full matrix at D13a.

Do not repeat verified preparation, joint transactions, configuration/reflection/
reference, contact/facade/geometry/query/live-control work. D3b remains unchecked
with identical wording. No other item started. Commit ID is in the Desktop roadmap.

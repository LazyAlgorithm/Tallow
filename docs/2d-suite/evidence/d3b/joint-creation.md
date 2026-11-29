# D3b checkpoint: scoped transactional joint creation

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `f6a926d82e536ab17ec909954898f6d2f5b237fa`; reviewed-pin
ancestry verified. Read Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md,
accepted D2 contract, [joint preparation](joint-preparation.md) and
[source changes](source-changes.md). Source worktrees unchanged.

## Change and boundary

`PhysicsJointCreation2D.Create` consumes prepared inputs and two complete body
assignment references. Both endpoints must resolve in the supplied scene's
current planar world. It refuses deferred ECS state, stale/foreign/dead endpoint
assignments and self constraints before creation. At least one endpoint must be
effectively dynamic in the provider; saved Rigidbody2D motion alone cannot make
a constraint between static/kinematic followers available.

Fixed and slider joints use their dedicated independent-frame/axis creation
entry points. Other kinds use CreateJoint. Hinge/slider limits and motors apply
before success returns. Configuration failure destroys the partial joint and
clears output. If destruction itself fails, RollbackFailed returns the partial
ID for caller recovery, never for active publication. The real provider's
successful rollback is exercised; injected destruction failure is not covered.
Provider creation refusal reports ProviderFailure; this helper does not invent
more specific native errors. Existing error ordinals and public ABI are unchanged.

This is an internal provider transaction, not the authored runtime system. It
does not resolve authored ObjectRefs, choose enabled/owner policy, register joint
ECS state, retain ownership records, synchronize edits or write Transform. The
caller must retain both full endpoint assignments and world/run ownership for
teardown/recovery and must check the typed result before publishing. Stop/body
destruction still dispose these manually created test joints through the provider.
SimulationStatus remains SynchronizationPending. Scene solver order, native
code, serialization and managed APIs are unchanged. D3c dispatch is untouched.

## Verification

Linux x64 Debug/JIT. Raw evidence: [joint-creation/](joint-creation/).

New host/player tests create and solve all five joint kinds through the helper.
Hinge and slider motors reach their independently asserted degree-authored and
world-metre limits. Tests exercise unavailable worlds, null scene, deferred ECS,
foreign endpoints, self constraints, same-body reassignment, retired runs,
destroyed endpoints, effective kinematic followers despite saved dynamic type,
unsupported controls and provider creation refusal. A deliberately invalid
hinge control reaches post-creation rejection; an impulse then moves the body
freely, proving no partial hinge remains. A valid retry resists that same
translation. Endpoint destruction removes the successful joint. A real 3D body
coexists on the same entity, remains live and receives no shared pose writes.
Existing preparation tests retain coverage of independent transformed frames;
this checkpoint does not claim new complete authored or owner conformance.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean registered worktree and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](joint-creation/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060` and generated API |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](joint-creation/scene-test.txt) PASS, including joint-creation and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](joint-creation/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-creation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-creation/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, fresh packed Linux Debug/JIT output | [Export](joint-creation/export-packed.txt) PASS; [exact command](joint-creation/export-command.txt), [output path](joint-creation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-creation/packed-scene-test.txt) and [baseline](joint-creation/packed-baseline.txt) PASS |
| Corresponding prior gates, every baseline byte, source preservation, generated API, ancestry, evidence links and whitespace | [Verification](joint-creation/verification.txt) PASS |

No compiler/runtime fixes needed. Both initial and expanded test runs passed;
retained logs are from final expanded run. Existing warnings and intentional
refusal diagnostics remain. Native/sanitizer suites not repeated (native
unchanged). Actual Rapier3D gates SKIP (archive not linked). No interactive
editor, new loose export, managed authoring, NativeAOT, replay/networking,
non-Linux, automatic authored simulation persistence or complete mixed-owner
conformance claimed. Full supported matrix remains D13a.

## Exact remaining work

1. Continue [source changes](source-changes.md#exact-remaining-work): whole-world
   immutable staging/publication/rollback/crash recovery/cleanup and external
   writer races; real asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional
   project metadata, selected-engine/player compatibility and ordered idempotent
   migrations. These prerequisites remain unfinished.
2. Consume prepared bodies in dedicated ECS runtime state/common lifecycle and
   scheduling. Resolve enabled/owner/effective motion; create, apply combine
   rules and bind transactionally; retain full assignment references for owned
   teardown; apply live edits/actions with diagnostics/recovery. Compounds,
   per-collider identity/material/mass and removal-before-first-contact-capture
   history remain. SynchronizationPending stays until synchronization exists.
3. Wire prepared joint creation into the authored synchronizer: resolve ObjectRefs
   to live same-scene/run assignments, enabled/owner/follower policy, retain
   endpoint ownership and publish ECS state only after successful creation.
   Handle partial rollback recovery, live edits, endpoint replacement/removal,
   joint removal, disable/reenable, stop/restart and diagnostics. The transaction
   helper is now verified; do not repeat its endpoint checks, dispatch, controls
   or normal rollback implementation.
4. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination. Cover parenting, freeze/recovery,
   late edits, follower listener/material/recontact/waking/action authority.
   Use facade SetStepMotion/history invalidation/exact commit acknowledgement;
   capture Contacts2D after final refresh then prune Bodies2D. Rapier3D support
   or explicit mixed-owner rejection remains.
5. Managed component/query APIs and regenerated bindings; full authored-feature,
   both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/error
   host/player conformance, working simulation project persistence and CCD
   limits. Full generation precedes Player compilation. Full matrix at D13a.

Do not repeat verified preparation, authored configuration/reflection/reference,
contact validation/assignment/reference, facade, geometry/query or live-control
work. D3b stays unchecked with identical wording. No other item started.
Commit ID is recorded in the Desktop roadmap.

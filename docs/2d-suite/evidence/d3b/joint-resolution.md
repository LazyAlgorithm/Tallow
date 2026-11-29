# D3b checkpoint: authored joint endpoint resolution

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `9f527f9fb7736e3a15817a0a0794b7c1d37f2946`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [body ownership](body-ownership.md) and [source changes](source-changes.md).
Verified reviewed-pin ancestry and source-worktree preservation.

## Change and boundary

`PhysicsJointResolution2D.Resolve` reads an authored Joint2D and its common
ObjectRef in the owning Scene, independent of Scene.Active. It requires play,
an immediate ECS world, a live same-scene owner and an enabled joint. Both
endpoints must be distinct, active and have enabled Rigidbody2D/Collider2D
handles. Unset, missing and destroyed targets are refused; there is no implicit
world anchor or substitution of a 3D component.

The helper validates each endpoint's ECS binding through Bodies2D against the
current scene/run, assignment generation, provider body and exact entity. It
then calls the existing joint preparation helper using both current Transforms
and the authored settings. Failure clears the complete result and returns a
typed resolution error, plus the specific preparation error when applicable.
It never creates a provider body/joint, changes ECS membership, edits authored
configuration or commits shared pose. Successful output carries full assignment
references and prepared inputs for the existing creation transaction.

This is an explicit synchronizer helper, not automatic joint synchronization.
Call immediately before creation on the main thread. The creation transaction
revalidates assignment scopes and effective provider motion, so replacement
between resolution and creation cannot target a new body. A snapshot does not
track subsequent enabled, setting, reference or Transform edits: the future
synchronizer must resolve again after such edits and retain joint ownership.
Resolution intentionally does not change the chosen pose owner/effective motion;
creation still rejects constraints without an effective dynamic endpoint.
Body poses/settings must already be synchronized by the caller. The pending
shared coordinator must supply that ordering. SimulationStatus remains
SynchronizationPending. No native ABI, serialized schema, managed API, Scene
solver order or D3c dispatch changes.

## Verification

Linux x64 Debug/JIT. Raw evidence: [joint-resolution/](joint-resolution/).
Host and packed player cover all five joint kinds through real Rapier2D
creation/teardown; owning-scene lookup while another Scene is active; missing,
self, disabled, inactive, removed-component and queued-destruction endpoints;
missing assignments, corrupted binding entity/generation and external provider
removal; deferred ECS refusal; invalid schema, axis and singular Transform;
repair/retry and full output clearing on every failure. Retained resolution
fails creation after endpoint replacement. Effective kinematic motion is checked
by creation without rewriting the authored Dynamic type. Pose/version and real
same-entity 3D body preservation are asserted. Scene round-trip, actual prefab
file/remapping and stop/restart resolve freshly created scoped bodies. Those
persistence tests explicitly create bodies: automatic authored simulation
persistence is still pending.

Initial build caught an incorrect Transform property name in the test; corrected
to LocalScale and the existing singular-frame diagnostic. That build log is
retained. A passing intermediate build reported an Entity inequality warning;
using the entity ID comparison removes it. Final build and host run include the
corrupted-binding/provider-removal cases.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean registered checkpoint/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Engine build](joint-resolution/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](joint-resolution/scene-test.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](joint-resolution/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-resolution/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-resolution/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](joint-resolution/export-packed.txt) PASS, [exact command](joint-resolution/export-command.txt), [output path](joint-resolution/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-resolution/packed-scene-test.txt) PASS, [packed baseline](joint-resolution/packed-baseline.txt) PASS |
| Corresponding gates, tracked baseline bytes, source preservation, ancestry, evidence links, append-only roadmap/checklist and whitespace | [Verification](joint-resolution/verification.txt) PASS |

Native code unchanged; native/sanitizer suites not repeated. Actual Rapier3D
gates SKIP (archive not linked). Interactive editor, managed authoring, new loose
export, NativeAOT, replay/networking, non-Linux, automatic authored simulation
persistence and full mixed-owner conformance remain unverified. Full supported
build matrix remains D13a.

## Exact remaining work

1. Continue [source changes](source-changes.md#exact-remaining-work): immutable
   whole-world staging/publication/rollback/crash recovery/cleanup and external
   writer races; actual asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional metadata,
   selected-engine/player compatibility and ordered idempotent migrations.
2. Consume prepared bodies/OwnedBodies2D through automatic ECS/common lifecycle
   synchronization after Starts; resolve owner/effective motion, live settings,
   actions and per-component diagnostics. Compounds/per-collider identity/material/
   mass and removal-before-first-contact-capture history remain. Integrate cleanup
   withholding into shared freeze/recovery policy. Do not repeat owned cleanup,
   reservations, private body rollback recovery or stop/restart work.
3. Consume this joint resolver and verified creation in automatic synchronization:
   owner/follower policy, joint ownership ledger and transient ECS publication,
   partial rollback recovery, live edits, endpoint replacement, disable/removal,
   stop/restart. Native endpoint auto-removal does not replace a joint ledger.
   Re-resolve after edits; do not retain this snapshot as an ownership record.
4. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action authority. Use
   SetStepMotion/history invalidation/exact commit acknowledgement; capture
   Contacts2D after final refresh then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains.
5. Managed component/query APIs and regenerated bindings; complete authored-feature,
   both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/error
   host/player conformance, working automatic simulation project persistence and
   CCD limits. Full generation precedes Player compilation; full matrix at D13a.

D3b remains unchecked with identical wording. No other item started. Local commit
ID is recorded in the Desktop roadmap.

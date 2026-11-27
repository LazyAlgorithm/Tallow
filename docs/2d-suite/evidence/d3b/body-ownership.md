# D3b checkpoint: scene-owned planar body lifetimes

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `28926227c3bf7b32d460f079717238201b26e4a3`. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract,
[body creation](body-creation.md) and [source changes](source-changes.md).
Reviewed-pin ancestry and source-worktree preservation checked.

## Change and boundary

`Scene.OwnedBodies2D.Create` consumes prepared settings and an explicitly chosen
effective motion through the verified body-creation transaction. Creation requires
play, an immediate ECS world, the owning scene, an active GameObject and enabled
Rigidbody2D/Collider2D handles. The scene retains complete successful assignments,
provider identity and registry generation in a ledger independent of removable
runtime `PhysicsOwnedBody2D` ECS data. It attaches that data on the existing mixed
GameObject entity; it never writes shared Transform or changes authored settings.
Borrowed test/native bodies remain outside the ledger.

The existing fixed pipeline sweeps owned lifetimes after script edits and before
physics. Missing/disabled authored components, inactive/destroyed objects, external
unbind, missing/replaced runtime state and externally removed provider bodies cause
exact release. Successful release destroys the provider body, unbinds the scoped
assignment and removes only matching ECS state. Native joints connected to a
released body follow the provider's existing destruction behavior. Reenable requires
an explicit fresh creation; retired references cannot release the new assignment.

The borrowed identity registry now reserves owned body IDs. Idempotent binding is
allowed, but explicit unbind/prune cannot make an owned body available for transfer.
A registry-generation or provider change refuses cleanup without touching the
provider or a replacement assignment. Stop attempts all releases, reports failure,
then retires ledger/ECS records before clearing bindings and disposing the entire
provider. Clear/restart and Scene destruction reuse that lifecycle.

Provider destruction failure retains the ledger, reservation and active ECS data
for retry. Explicit release failure also queues release independently of enabled
state, so the next fixed cleanup retries it. A creation rollback that cannot destroy its partial body retains the
unbound body privately with its owning provider/generation and reserves it against
adoption. It never publishes an active reference or ECS owned-body state. Fixed
cleanup retries these partial bodies. Any cleanup error withholds the 2D solve,
contact capture and pruning for that tick; a successful retry resumes one solve.
The existing 3D step still runs independently; the shared pose coordinator remains
pending. Direct provider queries can observe a partial native body until recovery;
its identity cannot resolve through Bodies2D as an active GameObject assignment.

This checkpoint installs owned cleanup, **not automatic authored creation**. The
future synchronizer must prepare current settings, choose ownership/effective
motion and call this service instead of discarding creation references. Handles
still report SynchronizationPending. Enabled membership is sampled at fixed-step
cleanup; intermediate remove/readd operations between samples are not separately
tracked. No authored live-edit synchronization, joint ownership, managed API,
serialized owner field, shared pose writes, native ABI or D3c dispatch added.
Scene still solves the two worlds separately.

## Verification

Linux x64 Debug/JIT. Raw evidence: [body-ownership/](body-ownership/).

Host and packed-player conformance covers null/foreign/disabled/inactive creation,
ordinary rollback, duplicate creation, deferred mutation refusal, exact once-only
release and same-entity transient state excluded from serialization. A real 3D
Rigidbody and shared XYZ/Transform version survive explicit 2D creation/release.
Nine fixed-step retirement cases cover each authored component disable/removal,
inactive parent, queued/immediate destruction, removed runtime state and external
native destruction. Reenable, stop/restart and Clear while playing protect new
assignments from old references. Borrowed peers survive owned cleanup; an existing
pair emits one removed Exit retaining its historical complete assignment; a native
joint retires with its owned endpoint.

A real Rapier2D world subclass injects only destruction/combine refusal. Tests
exercise provider release failure, retry and withholding solves/contact publication;
failed creation rollback retains a reserved unbound body, refuses adoption and
recovers on a later fixed tick before exactly one solve. Retiring the borrowed
registry and rebinding its body proves old cleanup cannot touch a replacement
assignment even while the same provider object remains live. Stop logs the expected
WorldChanged diagnostic and disposes the entire world.

Initial builds caught a Beef short-circuit variable-scope error (two attempts) and
an incorrect test enum name; corrected without compiler changes. The first host
run caught a test setup assertion: deactivating the object intentionally removed
its real 3D body. Setup now restores that body before measuring preservation.
Initial build/test logs are retained; final results and commands follow.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean registered checkpoint/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Engine build](body-ownership/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](body-ownership/scene-test.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](body-ownership/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](body-ownership/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](body-ownership/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](body-ownership/export-packed.txt) PASS, [exact command](body-ownership/export-command.txt), [output path](body-ownership/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](body-ownership/packed-scene-test.txt) PASS, [packed baseline](body-ownership/packed-baseline.txt) PASS |
| Corresponding gates, tracked baseline bytes, source preservation, ancestry, evidence links, append-only roadmap/checklist and whitespace | [Verification](body-ownership/verification.txt) PASS |

Native code unchanged; native/sanitizer suites not repeated. Actual Rapier3D gates
SKIP (archive not linked). Interactive editor, managed authoring, new loose export,
NativeAOT, replay/networking, non-Linux, automatic authored simulation persistence
and full mixed-owner conformance remain unverified. Full supported matrix stays D13a.

## Exact remaining work

1. Continue [source changes](source-changes.md#exact-remaining-work): immutable
   whole-world staging/publication/rollback/crash recovery/cleanup and external
   writer races; actual asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional metadata,
   selected-engine/player compatibility and ordered idempotent migrations.
2. Consume prepared body creation through OwnedBodies2D in automatic dedicated ECS
   synchronization/common lifecycle. Resolve owner/effective motion; wire creation
   after Starts, live settings/actions, validation and per-component diagnostics.
   Reenable must request a fresh assignment. Do not repeat owned cleanup, private
   rollback recovery, exact reservations or stop/restart work. Compounds, collider
   identity/material/mass and removal-before-first-contact-capture history remain.
   Failed cleanup currently withholds the 2D tick; integrate that failure into the
   future shared coordinator's explicit freeze/recovery policy.
3. Wire verified joint creation into authored ObjectRef lookup, enabled/owner/
   follower policy, retained joint ownership/ECS publication, partial rollback
   recovery, live edits, endpoint replacement/removal/disable/stop/restart. Native
   auto-removal when an endpoint dies does not replace an authored joint ledger.
4. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action authority. Use
   SetStepMotion, history invalidation and exact commit acknowledgement; capture
   Contacts2D after final refresh then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains.
5. Managed component/query APIs and regenerated bindings; complete authored-feature,
   both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/error
   host/player conformance, working simulation project persistence and CCD limits.
   Full generation precedes Player compilation; full supported matrix at D13a.

D3b remains unchecked with identical wording. No other item started. Commit ID is
recorded in the Desktop roadmap.

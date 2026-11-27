# D3b checkpoint: scene-owned planar joint lifetimes

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `801302d5b76fb5832f374247a95e4a49d154b58c`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [joint resolution](joint-resolution.md), [body ownership](body-ownership.md)
and [source changes](source-changes.md). Reviewed-pin ancestry and source-worktree
preservation verified. No other checklist item started.

## Change and boundary

`Scene.OwnedJoints2D` explicitly consumes authored endpoint resolution/preparation
and the existing creation transaction. Success publishes `PhysicsOwnedJoint2D`
beside the authored Joint2D on its existing entity. The scene retains full body
assignment references, authored settings and a joint reference scoped by provider,
registry generation and monotonically increasing assignment identity. The ledger
survives external removal/corruption of transient ECS state. Native handles and
ownership records are never serialized. Duplicate creation and deferred ECS
mutation are refused; resolution/preparation/creation diagnostics remain typed.

Failed native configuration normally rolls back without publication. Failed
rollback retains the partial joint privately, prevents duplicate creation on that
owner and retries cleanup before solving. It never publishes a successful reference
or active ECS state. Explicit release failure also remains pending while components
stay enabled. `JointStatus` is an additive read-only native/provider seam: 1 live,
0 absent/stale/foreign, -1 unavailable. Absence after external deletion or native
endpoint auto-removal completes cleanup; status failure retains ownership.

At each fixed step, joint cleanup precedes owned body cleanup. Removed/disabled/
inactive/destroyed endpoint components, changed target/settings, retired body
assignments and removed/corrupt runtime state retire the old joint. Cleanup failure
withholds owned body cleanup and planar integration/contact capture/pruning for
retry. The existing 3D step remains independent. Stop attempts all joints before
bodies, diagnoses failures and retires the ledger before provider disposal. Clear
and restart cannot reuse old joint authority. Explicit body release can still
auto-remove a native joint immediately; the joint ledger reconciles that absence
on the next sweep. This does not add a second world or GameObject.

Creation remains explicit. There is no automatic authored creation/recreation,
live joint control update or shared pose/follower authority policy. Joint data
edits release an old constraint; the future synchronizer must create the desired
replacement. Transform/scale-only edits and effective motion changes still need
coordinator synchronization; this service does not solve that policy. Runtime
components remain SynchronizationPending. No serialized schema, managed API,
D3c dispatch or shared transform writer changes.

## Verification

Linux x64 Debug/JIT. Raw evidence: [joint-ownership/](joint-ownership/).
Host and packed player exercise all five real Rapier2D joint kinds, complete
same-entity publication, duplicate/forged/deferred requests, serialization exclusion,
exact release and 13 retirement causes. Tests retain an actual 3D body and verify
unchanged shared XYZ/Transform version during explicit joint creation/release.
Stop/restart and Clear prove retired references cannot release a new joint.

A real native-world adapter injects configuration, destruction and status failures.
Tests verify ordinary rollback removes the joint, failed rollback retains a private
native joint, no duplicate/publication/solve occurs during failure, retry destroys
the actual partial, and solving resumes once. Failed joint cleanup leaves disabled
endpoint bodies intact until joint release succeeds. Registry retirement refuses
all old provider destruction calls; Stop retires failed records with world disposal.
The native suite tests all joint kinds and null/absent/stale/foreign/auto-removed
status, including the unavailable-provider stub. ASan/UBSan instruments the C++
bridge/tests; the pinned Rust provider archive remains uninstrumented.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Engine build](joint-ownership/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, no generated API changes |
| `python3 tools/test_physics2d_surface.py` | [Native suite](joint-ownership/native.txt) PASS, including new joint-status fixture and stub |
| `python3 tools/test_physics2d_surface.py --sanitize` | [ASan/UBSan suite](joint-ownership/sanitizers.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](joint-ownership/scene-test.txt) PASS, including new joint ownership and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](joint-ownership/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-ownership/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-ownership/exporter-build.txt) PASS |
| Engine SDK exporter, isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](joint-ownership/export-packed.txt) PASS; [exact command](joint-ownership/export-command.txt), [output path](joint-ownership/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-ownership/packed-scene-test.txt), [packed baseline](joint-ownership/packed-baseline.txt) PASS |
| Gate comparison, tracked baseline bytes, source preservation, ancestry, links, append-only roadmap/checklist and whitespace | [Verification](joint-ownership/verification.txt) PASS |

Verification initially compared packed gates against the prior host log, which
includes editor-only gates. Corrected the evidence comparison to use the prior
packed log; corresponding host and packed gates then passed. The initial partial
verification output is retained in joint-ownership/verification-initial.txt.

Builds and tests passed without targeted compiler/runtime fixes. The initial host
pass preceded extra cleanup-ordering/ordinary-rollback assertions; full generation,
host and Player build were rerun for those additions. Existing compiler warnings
and intentional refusal diagnostics remain. Actual Rapier3D gates SKIP (archive
not linked). Interactive editor, managed authoring, new loose export, NativeAOT,
replay/networking, non-Linux, automatic simulation persistence and full mixed-owner
conformance remain unverified. Full supported build matrix stays D13a.

## Exact remaining work

1. Continue [source changes](source-changes.md#exact-remaining-work): immutable
   whole-world staging/publication/rollback/crash recovery/cleanup and external
   writer races; actual asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional metadata,
   selected-engine/player compatibility and ordered idempotent migrations.
2. Consume prepared bodies/OwnedBodies2D in automatic ECS/common lifecycle creation
   after Starts; owner/effective motion, live settings/actions and per-component
   diagnostics. Compounds/per-collider identity/material/mass and removal-before-
   first-contact-capture history remain. Integrate cleanup withholding with shared
   freeze/recovery. Do not repeat owned body cleanup/reservations/recovery.
3. Consume OwnedJoints2D through automatic authored creation/recreation and diagnostics.
   Resolve again after edits; synchronize body poses/settings first. Implement live
   controls, geometry/scale edits, effective-motion/owner/follower limitations and
   replacement policy. Teardown on authored settings/target changes is implemented;
   automatic replacement is not. Do not repeat explicit resolver/creation, joint
   ledger/ECS publication, private rollback recovery or stop/restart cleanup.
4. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late edits
   and follower listener/material/recontact/waking/action authority. Use SetStepMotion,
   history invalidation and exact commit acknowledgement; capture Contacts2D after
   final refresh then prune Bodies2D. Rapier3D support or explicit mixed-owner
   rejection remains. Scene still solves worlds separately.
5. Managed APIs/regenerated bindings, complete authored-feature and both-body
   teleport/parent/off-plane/owner-transition/follower-joint/debug/error conformance,
   working automatic simulation project persistence and CCD limits. Full generation
   precedes Player compilation; full supported matrix at D13a. D3c stays separate.

D3b remains unchecked with identical wording. Local commit ID is in the Desktop
roadmap. No other item started.

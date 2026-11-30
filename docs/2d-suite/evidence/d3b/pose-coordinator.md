# D3b checkpoint: shared-pose coordinator

Verified portion, 2026-11-29. **D3b remains open.** This checkpoint resumed the
worktree at `21e7647a` and read the generated context, `ARCHITECTURE.md` and this
document. It covers owner-transition history reset and transactional
provider-failure recovery; earlier checkpoints in this file cover owner
resolution, persistence, follower motion, the single commit,
teleport/parenting, contact refresh, action authority, Rapier3D mixed owners and
the revision-2 owner-document advertisement. No other item started.

## Change and boundary

`TransformData` now carries the persisted shared pose policy
`physicsPoseOwner` (`Auto`, `Transform`, `Physics2D`, `Physics3D`). `Auto`
resolves enabled registered components with the D2 precedence (3D, then 2D, then
Transform); explicit owners never fall back. Non-default values serialize on a
`poseowner` line beside `transform`, so existing scenes, prefabs and held
stand-ins keep their exact bytes and Auto stays implicit. Invalid tokens are
ignored.

`PhysicsPoseCoordinator.bf` runs inside `Tick.Physics` when the scene has an
authored planar body or an explicit policy; a scene with none keeps the legacy
3D-only `Physics.Step` path. For a coordinated tick:

1. Resolve the owner of every object with a live authored 3D or 2D body. A
   resolution/capture failure freezes that object's physics writes with a
   diagnostic rather than transferring authority.
2. Turn every non-owner body into an effective kinematic follower
   (`PhysicsWorld.SetStepMotion` for 3D, `Physics2D.SetMotion` plus
   `SetKinematicTarget` for 2D) before either world captures tick-start
   followers. Real 3D transitions advance `BodyGeneration`; a restored body
   gets its authored motion back.
3. Capture planar Transform edits once (`PhysicsPoseMath.CaptureTransform`) and
   teleport only externally edited planar owners, never this coordinator's own
   commit.
4. Integrate each world exactly once (`PrepareStep`/`SolvePreparedStep` and
   `Physics2D.Step`).
5. Read back the owner without flushing, merge the selected channels through
   `PhysicsPoseMath.Merge` (planar XY/angle plus captured world Z, residual tilt
   and scale, or the 3D world pose), and publish one shared Transform commit.
6. Refresh 3D followers in the solved phase (`SetStepFollowerPose`, only when
   their tracked pose actually changes) and planar followers after their solve
   (only when their tracked XY/angle actually changes, so an unchanged follower
   does not disturb what it supports). Each moved 3D follower contributes its
   pre-movement and post-refresh endpoint snapshots to `WakeStepContactPeers`
   (the conservative union wakes sleeping peers it left or entered), then its
   cached solver contacts are invalidated through `InvalidateStepContacts`
   before the step completes. The planar world has no separate contact cache to
   invalidate: after `PrepareQueries`/`RefreshContacts` refresh the narrow phase,
   `RefreshPlanarFollowerContacts` probes each moved planar follower's (or
   teleported planar owner's) peers before and after the move through the new
   provider `ProbeBodyContacts` and wakes the sleeping dynamic union through
   `WakeBody`. `Contacts2D` is captured after that refresh, then `Bodies2D`
   prunes.
7. Acknowledge exactly the committed Transform version through
   `AcknowledgeStepTransform`; other 3D bodies publish through the new
   `CompleteStepExcept`. A failed commit stays unacknowledged for the next
   preparation.

Follower action authority is installed at the 3D facade. `PhysicsWorld` records
the bodies the coordinator made effective kinematic followers
(`SetStepFollower`, cleared when the authored motion comes back), and
`SetLinearVelocity`, `SetAngularVelocity`, `AddForce`, `AddTorque`,
`AddForceAtPosition` and `AddImpulse` now return the typed
`PhysicsActionError.NotAuthoritative` for them instead of writing state the next
commit would discard. Unavailable bodies return `UnknownBody`; every other body
keeps the old behaviour and the existing managed `Tallow.Physics` actions turn
the refusal into their existing `false`. A failed authored-motion restore keeps
the follower marked, so a stuck kinematic body cannot accept gameplay actions.
Planar `Rigidbody2D` still exposes no gameplay actions of its own; provider-level
`Physics2D.SetVelocity`/`Push` remain engine-facing seams (D3b5 managed actions).

Rapier3D is handled explicitly rather than limply. `PhysicsBackendWorld` gained
`SupportsFollowerContactRefresh`, set by Jolt and left false by Rapier3D because
it implements neither `ProbeBodyContacts`, `WakeRigidBodies` nor
`InvalidateBodyContacts`. A mixed object (both a live 3D and a live planar body)
whose 3D body would be a follower (`source != Physics3D`) is refused before any
motion transition or commit with the new typed
`PhysicsPoseCoordinatorError.UnsupportedProvider`: the coordinator freezes its
Transform authority, installs no follower, leaves the planar body at its
authored motion and lets neither solver publish the shared pose. The 3D-owned
case is still fully coordinated on Rapier3D, because its only follower is the
planar body whose Rapier2D peer probe and wake are installed. A 3D-only follower
on Rapier3D (no mixed owner) keeps the previous `FollowerContactFailed`
diagnostic; it is not a mixed-owner refusal.

Authored joints whose endpoint is a live planar follower report the new
`PhysicsAuthoringError2D.UnsupportedConstraint` from `Joint2D.SimulationStatus`:
the joint exists and the provider still holds it, but the shared commit owns
that endpoint's pose, so its limits are not authoritative. Once the endpoint
becomes the planar owner the same joint reports `Synchronized` again.

When ownership changes, the new owner applies on the next fixed tick, follower
velocities are cleared by the effective-motion transition, and both bodies are
synchronized to the committed pose. Transform edits after capture naturally
become next-tick external edits.

## Owner transitions and provider refusals

The coordinator now resets exact/rollback history when an object's resolved
authority changes, even when no effective motion class changes. A kinematic 3D
owner that becomes a kinematic follower under planar authority is the motivating
case: `SetStepMotion` sees a same-type transition and does not advance the shared
generation, so the coordinator-only `PhysicsWorld.InvalidateStepHistory` advances
`BodyGeneration` when `Prepare` resolves a different source (or frozen state)
than the previous tick. A steady ownership tick leaves it untouched, and body
creation/effective-motion transitions keep advancing it as before. This
invalidates `NetworkManagerLockstep` snapshots recorded under the old authority.
Planar history has no lockstep consumer yet (D3b5/D13a), so only the
coordinator's own planar version/pose state is reset there.

Provider refusals are transactional per channel. `Prepare` now checks every
planar mutation (`SetMotion`, `SetKinematicTarget`, `SetPose`) instead of
ignoring its result, and a refused 3D follower transition reports `MotionFailed`
without skipping the same entry's planar channel (the earlier `continue` dropped
that entry's planar teleport and capture). A refused planar teleport does not
stamp `lastVersion2D`, so the external edit stays pending and is retried on the
next tick. A refused planar follower motion does not claim the follower role; a
failed authored-motion restore (either world) keeps the follower role and its
non-authoritative action refusal, so the restore is retried instead of leaving a
stuck kinematic body. `CommitAndRefresh` records `planarSynced`, and
`Acknowledge` consumes the Transform version only for a planar body that
actually holds the tick's shared pose, so a failed readback, commit or follower
refresh cannot swallow a pending edit. Each channel preserves the shared commit
when the other refuses a mutation.

## Owner-document advertisement

`physicsPoseOwner` was persisted by the first D3b4 checkpoint, but revision 1 did
not advertise it: an older engine could read a document containing `poseowner`
and silently drop the line. Data revision 2 closes that hole.

- `EngineDataVersion.Current` is 2 in the engine, `Managed/Tallow.Build` and
  `tools/engine_versions.py`. Revision 2 means persisted shared physics pose
  ownership; project/export floors of 2 are accepted and 3 is still future.
- `SceneMigrations.Current` is 2, and 1 -> 2 is a rewrite-free additive step like
  0 -> 1. `SceneMigrations.Validate` accepts 0, 1 and 2.
- `SceneFormat` accepts `format 1 0` and `format 2 0`. `SceneFormat.Write` writes
  `2 0` whenever any scene object has a non-Auto owner, including a
  never-versioned scene; an existing `format 1 0` header is upgraded in place so
  repeated object-tree appends cannot leave an owner under a revision-1 header.
  A document once written as revision 2 keeps it after the owner is cleared.
- `SceneFormat.DataRevision` treats a format-1 document that already carries a
  `poseowner` line as revision 2. A save therefore raises the bound project's
  floor through the existing `ProjectMetadata.Activate` path even for owner
  content produced by the earlier checkpoint, and the next explicit save rewrites
  it as `format 2 0`. Saving through a selected engine or player that supports
  only revision 1 is refused before the document changes.
- Streamed cells keep the newest header when split or merged: the splitter copies
  the source major, and `AppendCellText` drops either known header and
  inserts/upgrades to the maximum revision.
- Existing revision-1 content without owners is unchanged: schema 0 stays
  untouched and versioned content stays `format 1 0`. No bulk conversion on open.

Change ownership is still explicit and applies on the next fixed tick through the
existing coordinator; this checkpoint changes only how that persisted policy is
advertised, loaded and written.

## Limits

- The deliberately strict `PhysicsColliderTransform2D` refuses authored
  colliders whose world frame is tilted or sheared (`UnsupportedFrame`, and
  `UnsupportedScale` for a non-box with unequal X/Y scale). That refusal is the
  off-plane authored-frame policy: such a body is inspectable and editable but
  never created, so the planar provider never receives a frame it cannot
  represent. A pose that reaches the coordinator still keeps world Z, residual
  tilt and scale through capture/merge (the [pose math](pose-math.md) gate covers
  that math); reconciling authored off-plane collision frames remains out of
  scope.
- 3D follower recontact/waking and cache invalidation are installed for the Jolt
  host, and planar follower/teleported-owner sleeper wake for Rapier2D. Both
  report `FollowerContactFailed` when a provider cannot probe or wake a peer
  instead of transferring authority. Listener/material policy remains pending.
  Follower force/velocity/point-action refusal is installed for the 3D facade and
  a joint with a follower endpoint now reports `UnsupportedConstraint`; the joint
  still keeps its provider limits, and planar gameplay actions do not exist yet
  for `Rigidbody2D`. The planar probe reads the last detection only, so a
  coordinated tick that withholds the 2D step also withholds its wake. Coordinator
  provider mutations are checked and retried as above; the 2D refusal branches
  have no host-gate fault injector yet, while the 3D refusal is covered by a real
  static-only mesh body.
- Both linked 3D hosts were exercised with the Rapier2D provider: Jolt coordinates
  every mixed owner, and Rapier3D coordinates the 3D-owned case while explicitly
  refusing a follower 3D body. Rapier3D still cannot probe, wake or invalidate a
  moved 3D follower's contacts, so it is refused rather than partially supported;
  giving it those seams would remove the refusal. Managed APIs, bindings,
  replay/networking, packed standalone runs and non-Linux targets stay
  D3b5/D13a work.

## Verification

Linux x64 Debug/JIT. Raw logs: `pose-coordinator/`. The new
`D3b pose-coordinator` gate covers a planar-owned object with both bodies
attached: XY/angle channels, planar twist, preserved world Z/scale, a
single-writer version check (0 or 2 per tick, never two worlds), 3D follower
tracking, Transform teleports reaching both worlds, preserve-world parenting, a
moving parent without a double-applied delta, reverse 3D ownership with a
kinematic planar follower, Transform ownership with no solver writer,
explicit-unavailable-owner freeze, Auto planar-only Transform writes, and
scene-format persistence/invalid-token handling. The new
`D3b pose-coordinator follower contacts` gate drops a sleeping 3D sphere onto a
planar-owned platform until it sleeps, moves the planar owner (whose 3D body is
a follower refreshed only after the solve), and checks the coordinator wakes the
sleeper, reports no `FollowerContactFailed`, and lets the body leave the
departed support. The new `D3b pose-coordinator planar follower contacts` gate
mirrors it in the planar world: a planar dynamic body sleeps on a platform whose
planar body is a follower of a 3D owner, an unchanged tick leaves it asleep,
moving the 3D owner moves the planar follower only after the 2D solve, and the
coordinator wakes the sleeper, reports no failure and lets it fall off the
departed support. `tests/physics2d/follower-contacts.cpp` covers the provider
directly: ordered nonsensor peer probing, count-only/partial buffers, sensor
exclusion, kinematic wake, post-move narrow-phase loss, sleeper wake and
invalid/cross-world handles.

The `D3b pose-coordinator action authority` gate marks the 3D body of a
planar-owned object as a follower and checks force, torque, point force, impulse,
linear velocity and angular velocity all return `NotAuthoritative` and change
nothing, while a 3D-owned object accepts the same calls and moves through the
shared pose. The `D3b pose-coordinator follower joint` gate creates an authored
rope from a planar follower to a planar dynamic body and checks `JointStatus` is
`UnsupportedConstraint`, then switches the endpoint to planar ownership and sees
`Synchronized`. The `D3b pose-coordinator rapier3d` gate selects the linked
Rapier3D host through `PhysicsBackends.Override3D`: a planar-owned mixed object
reports `UnsupportedProvider` and `SupportsFollowerContactRefresh == false`,
installs no 3D follower, leaves its planar body dynamic and keeps the shared
Transform version and pose untouched while the planar solver still integrates
internally; a 3D-owned mixed object reports no error, makes the planar body a
kinematic follower and drives it through the shared pose from the Rapier3D
owner's velocity. The gate restores the process-wide override when it leaves.
The new `D3b pose-coordinator owner transition` gate swaps authority between two
kinematic bodies (same motion class, so only the explicit reset can invalidate
history), checks `BodyGeneration` advances on the swap and stays put on a steady
tick, then gives a planar owner a static-only mesh 3D body: the follower
transition refuses with `MotionFailed`, yet a Transform edit still teleports the
planar owner and survives the shared commit. Host conformance is 81 `RESULT PASS`,
0 `FAIL`; the runner exits 133 from the
pre-existing Debug static-teardown trap after all PASS output. The unchanged 3D
fixture still reports `D1 RESULT PASS y=0.4800`, and the headless run exits 0.

`python3 tools/test_physics2d_surface.py` passes all fixtures. Its `ray-all` and
`stub` initializers were missing the `collider` field added by the compound-body
work (a pre-existing `-Werror=missing-field-initializers` break, unrelated to
this change); only those two test initializers were corrected.

The `D3b scene-format` gate now also covers the owner envelope: a fresh scene
with an explicit owner saves as `format 2 0` with a `poseowner` line and reloads
at revision 2, a cleared owner does not downgrade the document, a revision-1
owner document is readable, declares revision 2 to `DataRevision`, and is
upgraded on its next save, while untouched legacy content stays schema 0. The
`D3b scene-migrations` and `D3b minimum-engine` gates cover the additive
1 -> 2 step and accept a floor of 2 while still refusing 3.

| Command from the worktree root | Result/evidence |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | PASS; no native or managed API change, so no tracked generated API diff from this checkpoint ([raw](pose-coordinator/revision2-engine-build.txt)) |
| `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | PASS; the managed-build revision mirror reports `Current = 2` ([raw](pose-coordinator/revision2-managed-build.txt)) |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | 80 `RESULT PASS`, 0 `FAIL`, including the owner-envelope `D3b scene-format RESULT PASS` ([raw](pose-coordinator/revision2-scene-test.txt)); pre-existing Debug teardown exit 133 |
| Same Launcher/project `--headless --frames 9000` | D1 baseline PASS, unchanged y=0.4800 and lifecycle counters, exit 0 ([raw](pose-coordinator/revision2-baseline-headless.txt)) |
| `python3 tools/test_engine_data_version.py` | all 16 launcher/build/export/Python refusal cases PASS and floors 0, 1 and 2 are accepted ([raw](pose-coordinator/revision2-engine-data-version.txt)) |
| `python3 tools/test_physics2d_surface.py` | all native fixtures PASS from the previous checkpoint; unchanged here because no native code changed ([raw](pose-coordinator/planar-follower-contacts-native-surface.txt)) |
| Beef Launcher/workspace Debug build (`BeefBuild -config=Debug -platform=Linux64`) | PASS; only pre-existing warnings, `EXIT=0`, no native or managed API change |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | 81 `RESULT PASS`, 0 `FAIL`, including `D3b pose-coordinator owner transition RESULT PASS` ([raw](pose-coordinator/owner-transition-conformance.txt)); pre-existing Debug teardown exit 133 |
| Same Launcher/project `--headless --frames 9000` | D1 baseline PASS, unchanged y=0.4800 and lifecycle counters, exit 0 ([raw](pose-coordinator/owner-transition-baseline-headless.txt)) |

## Exact remaining work

Continue D3b4 from this checkpoint without repeating the installed owner
resolution, persistence, follower motion, single commit, acknowledgement,
teleport/parenting or contact-refresh work.

1. Follower listener/material policy. 3D follower force/velocity/point/impulse
   actions now refuse with `NotAuthoritative` and a joint with a planar follower
   endpoint reports `UnsupportedConstraint`; managed typed diagnostics and
   planar component actions remain D3b5. The 3D endpoint wake/invalidate
   compose, planar follower/owner-teleport sleeper wake and both
   provider-failure diagnostics are installed.
2. Owner-transition history reset is installed for the shared 3D generation
   (including same-motion-class owner swaps), and the coordinator now checks every
   planar mutation, keeps a refused teleport pending, retries failed restores and
   acknowledges only a planar body that actually holds the shared pose. What
   remains is a native fault injector or stub 2D provider to prove the
   `SetMotion`/`SetKinematicTarget`/`SetPose` refusal branches in a host gate; the
   3D refusal branch is covered by a real static-only mesh body. Rapier3D
   mixed-owner handling is an explicit refusal; implementing its
   probe/wake/invalidate seams would let it coordinate follower 3D bodies and
   remove that refusal. The off-plane authored-frame refusal is documented in
   Limits above, and owner-bearing documents now advertise revision 2.
3. Managed APIs/bindings, full authored-feature and both-body conformance,
   replay/networking, packed standalone and the full supported matrix (D13a).
   D3c callback dispatch stays separate.

D3b remains unchecked; managed APIs, listener/material policy, planar follower
actions and renderer-free full conformance are not installed.

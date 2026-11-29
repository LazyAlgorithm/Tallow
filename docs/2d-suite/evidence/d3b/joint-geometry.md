# D3b checkpoint: retained joint geometry changes

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `fcaf20f1ce88623f328c5069d5b03cd323560142`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [joint motion](joint-motion.md) and [source changes](source-changes.md).
Reviewed-pin ancestry and source-worktree preservation verified. No other item started.

## Change and boundary

Owned joints previously survived changes to their endpoints' scaled anchors and
orientations. Resolution validated the new geometry but retained the native joint
created from the old geometry. The ledger now retains its original prepared
creation snapshot. Before solving it compares freshly resolved body-local anchors
for every joint kind, plus fixed-frame and slider-axis directions where consumed.
Changed geometry retires the joint through existing owned release recovery.
Point constraints do not consume frame orientation and remain valid when only
that direction changes. Invalid frames continue to retire through resolution.

This comparison uses finite component values with absolute tolerance 1e-5 below
unit magnitude and relative tolerance 1e-5 above it, matching the scale of existing
TRS validation. Changes within this bound intentionally retain the native geometry.
It compares against creation, never the previous sweep, so incremental edits do
not accumulate unbounded drift. Unit directions avoid angle-wrap discontinuities.
Rigid world translation/rotation and depth changes retain body-local geometry.
A geometry change that does not affect the consumed anchors/directions need not
retire the constraint; collider geometry synchronization remains separate work.

Failed release keeps ownership, ECS publication and endpoints, withholding planar
solve/contact capture. Reverting an edit after release failure does not cancel the
pending release. Successful retry retires the old assignment before one resumed
step. Replacement remains explicit, resolving current settings afresh. No automatic
creation, body geometry/settings synchronization, shared pose writer, owner
selection, serialized schema, managed API or D3c dispatch changes were added.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [joint-geometry/](joint-geometry/).
Added host and packed tests cover all five joint kinds with edits to either
endpoint, ancestor scale, reflection and singular ancestry; 12 independent rigid
movements per trial cross angle wrapping and vary depth. Zero-anchor trials
isolate consumed orientation changes on either endpoint. Incremental small edits
verify tolerance and comparison against the original snapshot. Failure injection
covers retained endpoints, withheld solve/contact tick, edit reversal, successful
retry, stale-reference refusal and fresh explicit creation. Sweeps preserve shared
Transform versions, real attached 3D body and scoped planar body assignments.
These are explicit service tests; they do not implement mixed pose coordination.

The pre-fix regression reproduced 20 stale-geometry cases (the five singular-frame
cases already retired), plus the missing recovery behavior. Added independent
trial cleanup avoids assignment cascades. Final build and tests pass without
compiler/runtime fixes. Verification initially expected an incorrect export success
message; corrected the assertion to the actual Linux packaging message and retained
[initial verification](joint-geometry/verification-initial.txt). Native code unchanged; native/sanitizer suites not repeated.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short`; `git branch --show-current`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](joint-geometry/build-regression.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](joint-geometry/scene-regression.txt) FAIL as expected |
| Same full build after fix and extended tests | [Build](joint-geometry/engine-build.txt), [final build](joint-geometry/engine-build-final.txt) PASS; 731 regenerated bindings, unchanged ABI `7d53a43cda9c2060` |
| Same Launcher conformance command | [Host gates](joint-geometry/scene-test.txt) PASS, including new geometry and prior corresponding gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](joint-geometry/baseline-headless.txt) PASS; y=0.4800, contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-geometry/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-geometry/exporter-build.txt) PASS |
| Engine SDK exporter, fresh isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](joint-geometry/export-packed.txt) PASS; [exact command](joint-geometry/export-command.txt), [output](joint-geometry/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-geometry/packed-scene-test.txt), [packed baseline](joint-geometry/packed-baseline.txt) PASS |
| Gate comparison, baseline/source preservation, ancestry, ABI, evidence links, append-only roadmap/checklist and whitespace | [Verification](joint-geometry/verification.txt) PASS |

Existing compiler warnings and expected refusal diagnostics remain. Actual
Rapier3D gates SKIP (archive not linked). Interactive editor, managed authoring,
new loose export, NativeAOT, replay/networking, non-Linux, automatic simulation
persistence and complete mixed-owner conformance remain unverified. Full supported
build matrix stays D13a. Scene still solves worlds separately.

## Exact remaining work

Continue [joint motion](joint-motion.md#exact-remaining-work), with only its retained
joint geometry-staleness gap now closed. Do not repeat verified explicit body/joint
resolution, preparation, creation, ledger publication, cleanup/private recovery,
effective-motion eligibility or prepared geometry retirement.

1. Finish immutable whole-world staging/publication/rollback/crash recovery/cleanup,
   external-writer races, actual asset completion, immediate preview invalidation,
   offline reassignment/global orphan handling, revision activation, transactional
   metadata, selected-engine/player compatibility and ordered idempotent migrations.
   See [source changes](source-changes.md#exact-remaining-work).
2. Consume prepared bodies/OwnedBodies2D automatically after Starts with effective
   motion, live settings/actions/diagnostics, compounds/per-collider identity,
   material/mass and removal-before-first-contact-capture history. Integrate cleanup
   withholding with shared freeze/recovery.
3. Consume OwnedJoints2D automatically with fresh resolution after edits, body
   pose/settings synchronization, live controls and replacement/per-component
   diagnostics. This checkpoint retires changed prepared geometry; automatic
   geometry reconstruction/recreation and owner/follower selection remain pending.
4. Persist Transform ownership and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late edits,
   listener/material/recontact/waking/action authority. Use SetStepMotion, history
   invalidation and exact commit acknowledgement; capture Contacts2D after final
   refresh then prune Bodies2D. Rapier3D support or explicit mixed-owner rejection
   remains.
5. Add managed APIs/regenerated bindings, full authored-feature and both-body
   teleport/parent/off-plane/owner-transition/follower-joint/debug/error conformance,
   working automatic simulation project persistence and CCD limits. Full generation
   precedes Player compilation; full supported build matrix at D13a. D3c stays separate.

D3b remains unchecked with identical wording. Local commit ID is in the Desktop
roadmap. No other checklist item started.

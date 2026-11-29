# D3b checkpoint: retire stale owned body geometry

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `9cd4096b9ac524054789eabb5bff0107e89fef70`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [joint geometry](joint-geometry.md) and [source changes](source-changes.md).
Reviewed-pin ancestry and source-worktree preservation verified. No other item started.

## Change and boundary

Owned planar bodies previously survived authored collider and Transform geometry
edits with their old native shape. The ownership ledger now retains the prepared
creation snapshot. Pre-solve cleanup prepares current authoring and compares only
consumed primitive geometry: shape, signed body-local offset, box extents, circle/
capsule radius, capsule straight half-length and noncircle local orientation.
Invalid preparation also retires the assignment. Valid body/material/filter/sensor
settings changes still await synchronization; this checkpoint does not apply them.

Finite component comparisons allow absolute tolerance 1e-5 below unit magnitude
and relative tolerance 1e-5 above it. Comparison stays against creation, preventing
cumulative incremental drift. Directions compare modulo a half turn because boxes
and capsules have this symmetry; offsets compare independently. Circles consume
no orientation. Rigid planar motion/depth, valid Z scale, unused shape dimensions
and equivalent symmetric reflections retain geometry. This does not synchronize
body poses after teleports: pose ownership and the Scene coordinator remain pending.

Endpoint release, including an explicit release request, first retires every owned
joint referencing that complete body assignment. This includes private joint
rollback entries and updates their ECS publication before destroying the body;
native automatic removal alone left stale owned joint assignments. A failed joint
release prevents endpoint destruction. Any joint/body release failure retains
pending ownership and withholds planar solve/contact capture until retry, even if
the triggering geometry edit is reversed. Successful retry retires the assignment;
fresh creation remains explicit. Borrowed bodies are not claimed by this service.

No automatic creation/reconstruction, owner selection, shared pose writes, saved
schema, managed API or D3c dispatch changes were added. Scene still solves worlds
separately. No complete mixed-owner conformance or automatic simulation persistence
pass is claimed.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [body-geometry/](body-geometry/).
The new regression reproduced stale retention for all 21 initial shape/edit
combinations and the capsule segment, drift and connected release cases. Final
coverage includes 30 combinations across box/circle/capsule: local/ancestor scale,
offset, dimensions, reflection, singular ancestry, shape replacement, tilt, shear
and nonfinite offset. Twelve rigid parent movements per combination cross angle
wraps and change depth without retiring geometry. Reflected orientation tests
isolate local direction consumption. Small edits test roundoff and original-snapshot
drift. Unused box radius/Z scale and symmetric reflection retain assignments.
Cleanup preserves Transform versions/positions and actual attached 3D bodies.

Failure injection tests body and connected-joint release failures, withheld solve/
contact tick, edit reversal, exact retirement, unaffected peer assignment and fresh
explicit creation. Both disabling and editing an already-contacting body publish
one removed Exit with historical assignment and preserve its borrowed sensor peer.
The existing joint geometry/motion/lifetime suites continue to pass.

Initial compilation required Beef private access syntax and scalar vector negation;
[initial build](body-geometry/engine-build.txt) retains diagnostics. The first runtime
run passed all previous gates and new retirement/recovery cases except a drift
assertion: 19e-6 scale change on a 0.5 half-extent stayed within absolute tolerance.
The test now crosses the intended threshold; [initial run](body-geometry/scene-test-initial.txt)
is retained. Separated 3D test peers avoid unrelated overlap-induced tilt during
fixed steps. Final expanded build and runtime tests pass.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](body-geometry/build-regression.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](body-geometry/scene-regression.txt) FAIL as expected |
| Same full build after fix/expanded tests | [Build](body-geometry/engine-build-final.txt), [expanded build](body-geometry/engine-build-expanded.txt) PASS; 731 regenerated bindings, unchanged ABI `7d53a43cda9c2060` |
| Same Launcher conformance command | [Host gates](body-geometry/scene-test.txt) PASS including body geometry and prior corresponding gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](body-geometry/baseline-headless.txt) PASS, unchanged y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](body-geometry/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](body-geometry/exporter-build.txt) PASS |
| Engine SDK exporter, fresh isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](body-geometry/export-packed.txt) PASS; [exact command](body-geometry/export-command.txt), [output](body-geometry/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](body-geometry/packed-scene-test.txt), [packed baseline](body-geometry/packed-baseline.txt) PASS |
| Gate comparison, baseline/source preservation, ancestry, ABI, evidence links, append-only roadmap/checklist and whitespace | [Verification](body-geometry/verification.txt) PASS |

Existing compiler warnings and expected refusal diagnostics remain. Native source
unchanged; native/sanitizer suites not repeated. Actual Rapier3D gates SKIP (archive
not linked). Interactive editor, managed authoring, new loose export, NativeAOT,
replay/networking, non-Linux, automatic simulation persistence and complete
mixed-owner conformance remain unverified. Full supported matrix stays D13a.

## Exact remaining work

Continue [joint geometry](joint-geometry.md#exact-remaining-work), with only retained
body geometry retirement and ordered endpoint/joint release now added. Do not
repeat verified explicit body/joint resolution, preparation, creation, ledgers,
cleanup/private recovery, effective joint motion or body/joint geometry retirement.

1. Finish immutable whole-world staging/publication/rollback/crash recovery/cleanup,
   external-writer races, actual asset completion, immediate preview invalidation,
   offline reassignment/global orphan handling, revision activation, transactional
   metadata, selected-engine/player compatibility and ordered idempotent migrations.
   See [source changes](source-changes.md#exact-remaining-work).
2. Consume prepared bodies/OwnedBodies2D automatically after Starts with effective
   motion, live settings/actions/diagnostics, geometry reconstruction/replacement,
   compounds/per-collider identity/material/mass and removal-before-first-capture
   history. Integrate cleanup withholding with shared freeze/recovery. Geometry
   edits currently retire bodies; automatic replacement remains absent.
3. Consume OwnedJoints2D automatically with fresh resolution after edits, body
   pose/settings synchronization, live controls and replacement/per-component
   diagnostics. Body release now retires connected owned joints before endpoint
   destruction; recreation and owner/follower selection remain pending.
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

D3b remains unchecked with identical checklist wording. Local commit ID is in the
Desktop roadmap. No other checklist item started.

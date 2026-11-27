# D3b checkpoint: synchronize retained joint controls

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `114fc61c9df38c5cb1aac60688d192a0336b652b`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [body geometry](body-geometry.md) and [source changes](source-changes.md).
Reviewed-pin ancestry and source-worktree preservation verified. No other item started.

## Change and boundary

The retained joint ownership sweep previously destroyed a joint on every authored
edit. Hinge and slider limits/motors now update the existing provider constraint
before planar solving. Fresh resolution still validates authoring, body-local
geometry and complete endpoint assignments/effective motion. Construction fields,
endpoint changes, invalid authoring, geometry changes and non-hinge/slider edits
still retire through the existing release/retry path; replacement remains explicit.

Only the nine control fields can change in place: limit/motor enabled flags,
minimum/maximum, target position/velocity, motor stiffness/damping and force cap.
Hinge values convert from saved degrees to provider radians through the common
preparation helper; slider values remain metres. Successful configuration updates
the retained authored snapshot without changing the assignment, creation geometry,
ECS publication or saved data. Unchanged controls make no provider call or wake.

Configuration failure retains ownership and a pending-controls flag; the Scene
withholds planar solve/contact capture. The next sweep retries current authoring,
even if it equals the last acknowledged value: a provider can fail after mutation.
Only successful configuration clears that uncertainty. A newer valid control edit
is consumed on retry. Removal/invalidity supersedes configuration recovery and
retires the constraint, with existing failed-release recovery. Sweep iterates a
stable ownership snapshot while updating the ledger. Scene diagnostics now name
joint synchronization as well as teardown failures.

No automatic creation/replacement, body synchronization, owner selection, shared
pose writes, persisted schema, managed API or D3c dispatch changes were added.
The 3D world still steps separately while planar recovery is pending; this is not
the shared freeze/recovery policy required by the future pose coordinator.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [joint-live-controls/](joint-live-controls/).
The pre-fix host run reproduced both hinge/slider assignment loss and recovery
failures. Initial test compilation corrected an immutable local; initial source
compilation added the mutable value copy required by Beef. Both diagnostics are
retained. Final host tests pass all preceding corresponding gates plus:

- Retained hinge/slider velocity motors reach both limits; position motors reach
  their targets using authored units. Changed motors wake sleeping endpoints.
- Both enable flags, bounds, target position/velocity, stiffness/damping and force
  cap update in place. Disabling controls retains the assignment. Unchanged controls
  make no calls and preserve sleep; authored data, Transform versions and attached
  actual 3D bodies/scoped planar assignments remain intact.
- Injected failures before and after provider mutation retain the joint; fixed
  ticks withhold planar solving and contact capture. Edit reversal retries uncertain
  state. Success resumes exactly one solve/capture with the original assignment.
- Deferred ECS mutation refuses configuration. Latest edits are acknowledged once
  on recovery. Removal during configuration recovery follows failed-release retry;
  malformed controls retire without passing invalid settings to the provider.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Initial test compile](joint-live-controls/build-regression.txt) corrected; [regression build](joint-live-controls/build-regression-fixed.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](joint-live-controls/scene-regression.txt) FAIL as expected |
| Same full build after fix/expanded tests | [Initial compile](joint-live-controls/engine-build.txt) corrected; [build](joint-live-controls/engine-build-final.txt), [expanded build](joint-live-controls/engine-build-expanded.txt) PASS; 731 regenerated bindings, unchanged ABI `7d53a43cda9c2060` |
| Same Launcher conformance command | [Initial host](joint-live-controls/scene-test-initial.txt), [final host](joint-live-controls/scene-test.txt) PASS including new and prior corresponding gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](joint-live-controls/baseline-headless.txt) PASS, unchanged y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-live-controls/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-live-controls/exporter-build.txt) PASS |
| Engine SDK exporter, fresh isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](joint-live-controls/export-packed.txt) PASS; [exact command](joint-live-controls/export-command.txt), [output](joint-live-controls/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-live-controls/packed-scene-test.txt), [packed baseline](joint-live-controls/packed-baseline.txt) PASS |
| Gate comparison, baseline/source preservation, ancestry, ABI, evidence links, append-only roadmap/checklist and whitespace | [Verification](joint-live-controls/verification.txt) PASS |

Existing warnings and expected refusal diagnostics remain. Native code unchanged;
native/sanitizer suites not repeated. Actual Rapier3D gates SKIP (archive not
linked). Interactive editor, managed authoring, new loose export, NativeAOT,
replay/networking, non-Linux, automatic simulation persistence and complete
mixed-owner conformance remain unverified. Full supported matrix stays D13a.

## Exact remaining work

Continue [body geometry](body-geometry.md#exact-remaining-work), with only retained
hinge/slider control synchronization now added. Do not repeat verified explicit
body/joint resolution/preparation/creation, ledgers/cleanup/private recovery,
effective joint motion, body/joint geometry retirement, ordered endpoint release
or retained joint control synchronization/recovery.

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
   pose/settings synchronization, construction/geometry replacement and per-component
   diagnostics. Live hinge/slider controls are implemented for explicitly created
   owned joints; automatic creation/recreation and owner/follower selection are not.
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

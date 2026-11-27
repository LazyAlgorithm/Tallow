# D3b checkpoint: retained joint effective-motion eligibility

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `0d3189f532e7b07da3c4ef3a4a923e77d61f2a56`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [joint ownership](joint-ownership.md) and [source changes](source-changes.md).
Reviewed-pin ancestry and source-worktree preservation verified. No other item started.

## Change and boundary

Effective motion changes previously preserved every owned joint, even when both
endpoints became static/kinematic. That allowed a retained constraint whose
creation with the same current motion was refused. Creation and pre-solve owned
cleanup now share scoped endpoint validation and the requirement for at least
one effective dynamic endpoint. Negative native status is rejected before bit
flags are inspected. Saved Rigidbody2D body types do not determine eligibility.

A dynamic endpoint can constrain a static or kinematic follower. Without either
dynamic endpoint the joint retires before body cleanup and planar solve. Existing
failed-release recovery retains its authority, publication and endpoints while
withholding planar solving/contact capture. Retry finishes retirement even if an
endpoint becomes dynamic again; restoring authority permits a fresh explicit
creation with a new assignment. There is no automatic recreation, owner selection,
shared Transform write, new serialized field, managed API or D3c callback change.
Geometry/scale-only edits and live controls remain pending.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [joint-motion/](joint-motion/).
The added host/packed tests cover all nine effective motion pairs across all five
joint kinds. They assert native joint presence, same-entity ECS publication,
ledger count, exact destruction counts and typed creation refusal with cleared
output. Fault injection exercises failed release, withheld solve/contact tick,
retained endpoints, authority restoration before retry, one resumed integration,
fresh assignment and stale-reference protection. Saved types remain Dynamic;
scoped bodies and a real attached 3D body survive. Creation and sweep preserve
Transform version/XYZ; fixed steps preserve XYZ while the existing 3D publisher
normally increments Transform version.

The pre-fix run reproduced the missing retirement (subsequent attempts cascade
because the unretired assignment blocks fresh creation). The first post-fix run
passed motion checks but failed an overly strict test expectation: it checked
Transform version across a normal 3D fixed step. Split that assertion to check
version around joint operations and position across fixed steps; production code
needed no further change. Both initial logs are retained. Verification initially expected the game title
in exporter output; corrected that check to its actual Linux packaging success
message and retained the partial verification log.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](joint-motion/build-regression.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](joint-motion/scene-regression.txt) FAIL as expected |
| Same full build after fix/test correction | [Final build](joint-motion/engine-build-final.txt) PASS; 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060` |
| Same Launcher conformance command | [Host gates](joint-motion/scene-test.txt) PASS, including new motion trials and prior corresponding gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](joint-motion/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-motion/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-motion/exporter-build.txt) PASS |
| Engine SDK exporter, fresh isolated tracked-baseline copy, Linux Debug/JIT packed output | [Export](joint-motion/export-packed.txt) PASS; [exact command](joint-motion/export-command.txt), [output](joint-motion/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](joint-motion/packed-scene-test.txt), [packed baseline](joint-motion/packed-baseline.txt) PASS |
| Gate comparison, baseline/source preservation, ancestry, ABI, evidence links, append-only roadmap/checklist and whitespace | [Verification](joint-motion/verification.txt) PASS |

Existing compiler warnings and expected refusal diagnostics remain. Native code
unchanged; native/sanitizer suites not repeated. Actual Rapier3D gates SKIP
(archive not linked). Interactive editor, managed authoring, new loose export,
NativeAOT, replay/networking, non-Linux, automatic simulation persistence and
complete mixed-owner conformance remain unverified. Full supported build matrix
stays D13a. These tests exercise effective-motion policy directly, not an installed
Scene owner coordinator. Scene still solves worlds separately.

## Exact remaining work

Continue [joint ownership](joint-ownership.md#exact-remaining-work), with only its
retained-joint effective-motion eligibility gap now closed. Do not repeat verified
body/joint ownership, resolution, creation, cleanup and private recovery.

1. Finish whole-world immutable staging/publication/rollback/crash recovery/cleanup,
   external-writer races, actual asset completion, immediate preview invalidation,
   offline reassignment/global orphan handling, revision activation, transactional
   metadata, selected-engine/player compatibility and ordered idempotent migrations.
   See [source changes](source-changes.md#exact-remaining-work).
2. Consume prepared bodies/OwnedBodies2D automatically after Starts with effective
   motion, live settings/actions/diagnostics, compounds/per-collider identity,
   material/mass and removal-before-first-contact-capture history. Integrate cleanup
   withholding with shared freeze/recovery.
3. Consume OwnedJoints2D automatically with fresh resolution after edits, body
   pose/settings synchronization, live controls and geometry/scale changes,
   replacement and per-component diagnostics. This checkpoint retires constraints
   without effective dynamic endpoints; it does not decide owners/followers or
   recreate constraints when authority returns.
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

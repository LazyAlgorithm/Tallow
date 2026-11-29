# D3b checkpoint: effective motion through the 3D facade

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `3fc9785e42eef59222e7f55c770c265994c8deb6`. Read the
Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract,
[last checkpoint](ray-all.md), [original backend motion work](body-motion.md)
and [persistence prerequisites](source-changes.md). Reviewed-baseline ancestry
verified. Source/compiler/provider worktrees remain intact.

## Change and limits

The existing backend motion API did not update PhysicsWorld's dynamic/kinematic
flags or moving-body list. Using it directly from a future owner coordinator
would leave static-to-moving bodies out of Transform publication, keep
moving-to-static bodies in that list and prepare followers with the wrong
movement path. `PhysicsWorld.SetStepMotion` now performs the backend transition
and updates facade bookkeeping together. It preserves authored Rigidbody data,
identity, pending Transform edits, layer/debris metadata and world membership.
Only real successful transitions advance BodyGeneration, letting existing
network history consumers discard old configurations. Same-type calls preserve
sleep and generation. Invalid type/ID, an in-flight step, an externally owned
character body, an inactive-world body or an unsupported shape returns a typed
error before changing facade bookkeeping. Static removal repairs the swapped
moving entry's index; subsequent transitions and teardown reuse that index.

`AcknowledgeStepTransform` accepts the exact shared commit's Transform version
only in the solved phase, before `CompleteStep(false)`. This prevents a committed
solver pose from being treated as an external teleport at the next prepare. A
late local or ancestor edit refuses the stale acknowledgement and stays pending
for the next tick. The method neither writes Transform nor updates a backend
pose; the caller must finish candidate selection/follower refresh and validate
their success before acknowledging. It does not enforce one writer by itself.

These are internal coordinator seams. Scene still calls the legacy 3D Step and
then the independent 2D Step. No owner policy, authored planar components,
managed API, persistence migration or D3c dispatch was added. Direct snapshot
restore across motion changes remains unsupported: BodyGeneration invalidates
existing network history consumers, but raw SaveExact/RestoreExact callers must
discard their own snapshots. No cross-transition replay or networking pass is
claimed. No native/provider implementation changed.

## Verification

Linux x64 Debug/JIT. Logs: [facade-motion/](facade-motion/).

The new real-Jolt facade fixture repeatedly changes three bodies through all
effective types, checking actual simulation/publication, mass/impulse response,
kinematic target preparation, static holds, sleeping no-op, layer/debris
retention, moving-list slot repair, generation invalidation and teardown. Real
triangle-mesh refusal leaves tracking unchanged. Actual character inner-body and
world-state withdrawal/reentry exercise membership restrictions. Prepared/solved
phases reject transitions. Coordinator-style candidate readback, a single pose
write, exact acknowledgement and release avoid a second publication/fake
teleport. Late local and parent edits are retained, consumed once at next
prepare, preserve velocity and off-plane position, and do not double the parent
delta. These exercise the facade seam, not an installed both-body coordinator.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean checkpoint, registration/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](facade-motion/engine-build.txt) PASS; bindings regenerated at unchanged ABI, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](facade-motion/scene-test.txt) PASS, including facade-motion and all prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](facade-motion/baseline-headless.txt) PASS, y=0.4800/Ground/trigger/ray/hierarchy/Start once/Destroy |
| After binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](facade-motion/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](facade-motion/exporter-build.txt) PASS; tools/dotnet_sdk.py selects SDK |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](facade-motion/export-packed.txt) PASS; [exact command](facade-motion/export-command.txt), [output](facade-motion/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](facade-motion/packed-scene-test.txt), [baseline](facade-motion/packed-baseline.txt) PASS |
| Prior corresponding gates, every tracked fixture byte, source fingerprint, ancestry, evidence links, append-only roadmap/identical checklist and whitespace | [Verification](facade-motion/verification.txt) PASS |

Initial Beef compilation rejected short-circuit out-variable scope
([log](facade-motion/engine-build-initial.txt)); split the guards. Expanded
test compilation caught an int/int32 cast and MeshVertex's required constructor
([log](facade-motion/engine-build-tests.txt)); corrected both and reran the full
build/gates. Existing warnings/refusal diagnostics remain. Native/sanitizer
suites were not repeated because native code is unchanged. Actual Rapier3D
facade gates SKIP (archive not linked); Jolt-specific character/mesh cases do not
claim Rapier conformance. Interactive editor, new loose export, NativeAOT,
authored planar persistence, networking/replay and non-Linux execution remain
unverified. Full supported build/runtime matrix stays at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, rollback/crash recovery/cleanup, emptied-cell
   deletion/restoration/termination/external-writer races, real asset completion,
   immediate preview invalidation/offline reassignment/global orphan handling,
   revision activation/transactional metadata/selected-engine gates/idempotent
   migrations. Do not repeat verified streaming fixes.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers/body mapping, material assets/joints
   and full scene/prefab/project persistence. Wire live controls/point actions
   and full geometry preparation/local angle into synchronization with collider
   disable/diagnostic/recovery. Compound mass/per-collider identity/materials and
   public fixed-joint local-frame degree conversion remain.
3. Persist shared Transform ownership; install guarded Scene capture/prepare/
   solve/readback/follower-refresh/single-commit coordination, parent validation,
   freeze/recovery/late edits and follower listener/material/recontact/waking/
   recovery/action authority. Use SetStepMotion between steps, retain authored
   types, discard history on real transitions, and acknowledge the exact shared
   commit only after successful refresh before CompleteStep(false). Do not call
   the backend transition directly and leave facade flags stale. Acknowledgement
   alone does not validate candidate authority, order dependent parent/child
   commits, synchronize a follower or queue late changes. Rapier3D support or
   explicit mixed-owner rejection remains. TransformData lacks owner policy;
   Scene still solves worlds separately.
4. Managed components/queries (including all-hit rays)/degree conversion and
   regenerated bindings; complete authored-feature and same-GameObject both-body
   teleport/parent/off-plane/owner-transition/follower-joint host/player
   conformance, dimension-local contacts/queries, debug draw, teardown/errors and
   provider CCD limits. D3c callbacks remain separate.

Do not repeat verified facade-motion/commit acknowledgement, ray-all, fixed-
frame, reflected-frame, geometry/pose adapters, live controls, point actions or
streaming fixes. Full binding generation precedes Player compilation. Checklist
unchanged and unchecked; no other item started. Commit ID is in Desktop roadmap.

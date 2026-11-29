# D3b checkpoint: streamed cell hierarchy validation

Verified portion, 2026-11-27. **D3b remains open.** Resumed the clean registered
`feature/2d-suite` worktree at `bd2ce4851c7a736f1df4e3c2a9f80ca99c9cbc68`
from [unloaded stand-ins](unloaded-standins.md). Read Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract. Reviewed baseline
ancestry verified; source/compiler/Rapier worktrees intact.

## Change and boundaries

Streamed cells now validate object identities and their entire parent graph
before activation or save preparation. Invalid/zero/duplicate IDs, live ID
collisions, parent cycles and missing external parents produce errors before
entities, components or wakes are created. External parents and their ancestors
must belong to the persistent always-loaded folder hierarchy that the stand-in
projection reproduces. Reparenting within that hierarchy uses the current folder
pose as before. Deleting a folder or moving it under a nonfolder refuses the
operation; it never silently reinterprets a saved local pose as a root pose.
Restore the referenced folder identity/hierarchy to retry. Automatic orphan repair
or deleted-folder edits to unloaded cell text are not implemented.

The same validation runs on held/disk save preflight, synchronous/background
activation and isolated stand-in projection. Held text is consumed only after
successful activation. Save preflight runs before OnBeforeSave and moved-cell
loads. The shared object reader now uses the existing unsigned ParseId helper
for object/parent IDs, matching reference fields and preserving IDs above
Int32.MaxValue. No new format, minimum revision, managed API, ABI, authored physics
component, ownership policy, coordinator or D3c callback was added.

This validates one fragment against current live folders; it is not a complete
scene grammar/reference validator or cross-unloaded-cell global ID scan. It does
not freeze source bytes against concurrent changes, prepare moved-cell merges
without activation, roll back earlier disk writes or recover interrupted saves.
Validation walks ancestry per object; no large-world performance claim.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended branch/checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full engine build](cell-hierarchy/engine-build.txt) PASS; regenerated 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](cell-hierarchy/scene-test.txt) PASS, new `D3b cell-hierarchy RESULT PASS` and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](cell-hierarchy/baseline-headless.txt) PASS |
| After full generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](cell-hierarchy/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](cell-hierarchy/exporter-build.txt) PASS; existing tools/dotnet_sdk.py SDK selection |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](cell-hierarchy/export-packed.txt) PASS; [exact command](cell-hierarchy/export-command.txt), [output](cell-hierarchy/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](cell-hierarchy/packed-scene-test.txt) and [baseline](cell-hierarchy/packed-baseline.txt) PASS |
| Explicit runtime assertions, fixture/source preservation, ancestry, evidence links and whitespace | [Verification](cell-hierarchy/verification.txt) PASS |

New tests place invalid references, self/two-object cycles, duplicate/live IDs
and invalid numeric identities into a valid-version disk cell, including failures
after otherwise valid objects. Save/Save As and activation refuse with scene,
IDs, membership, counters and main/cell/stand-in bytes intact. Forward internal
references are accepted. A folder reparented under another folder saves and
activates correctly. Deletion while held refuses synchronous/background activation
and retains exact held edits. Recreating the folder identity restores retry;
nonfolder ancestry refuses until repaired, then save and activation restore one
body and the correct parent. Unsigned object and parent IDs 3000000001/3000000000
are checked through actual shared-reader activation.

The [initial build](cell-hierarchy/engine-build-initial.txt) failed because Beef
pattern variables introduced inside negated short-circuit conditions were not
available after the guard. Explicit parsing fixed it in one targeted correction.
[Intermediate build](cell-hierarchy/engine-build-intermediate.txt) and
[host tests](cell-hierarchy/scene-test-intermediate.txt) passed; final build also
removes the new shadow warning and includes the unsigned-ID regression. No
runtime failure occurred. Existing warnings and expected refusal diagnostics
remain. Real combined Rapier3D gates SKIP because its archive is absent. Native
sources unchanged, so sanitizer tests were not repeated. No new loose export,
interactive editor, NativeAOT, replay/networking, authored/mixed-owner or non-Linux
pass claimed. Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Complete world preparation without live moved-cell merges, including all
   loaded/held/unloaded documents and stand-ins. Define cell reassignment after
   folder movement and immediate invalidation before save. Stage/publish the
   whole world with rollback/interruption-safe recovery; test IO failures,
   process termination, source races and cleanup. Missing-parent rejection and
   persistent-folder reparenting are covered here; automatic orphan repair and
   global cross-cell identity/reference validation remain unimplemented. Do not
   repeat completed save-time stand-in/floating-origin work.
2. Complete minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered/idempotent migrations in
   [minimum-engine.md](minimum-engine.md). Revision 1 does not cover ownership;
   finish these prerequisites before persisting authored owner semantics.
3. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state, registration/queries,
   lifecycle, filters, mappings, validation and persistence beside 3D components.
   Connect joint controls, public degree conversion and break forces. Add shared
   Transform owner policy/default/validation and Scene capture/prepare/solve/
   readback/final follower refresh/single commit. Scene still solves worlds
   separately; TransformData has no owner policy.
4. Resolve listener/material/recontact policy, follower waking/cache refresh,
   provider recovery and Rapier3D support or explicit mixed-owner rejection.
   Test same-GameObject dual-body teleports, parenting, off-plane pose, transitions
   and follower joints. Complete managed APIs, debug draw/errors, dimension-local
   GameObject contacts/queries, bindings, scene/prefab/project persistence and
   authored-feature host/standalone mixed-world conformance. D3c stays separate;
   prior checkpoints retain detailed ownership/replay requirements.

D3b stays unchecked with identical wording; no other item started. Full binding
generation precedes Player compilation on resume.

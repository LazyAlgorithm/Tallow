# D3b checkpoint: prepare offline cell merges without activation

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `27380a3c435732f0e8e4cf41d745b22c144a32c6` from
[cell hierarchy validation](cell-hierarchy.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and persistence checkpoint
remaining work. Reviewed baseline ancestry verified; source/compiler/Rapier
worktrees intact.

## Change and boundaries

Saving a live object moved into a held or disk-only cell previously called
`LoadNow` before writing. This activated the cell's other components and consumed
held edits even if a later destination write failed. SaveWorld now captures
authoritative cell text for loaded, held and disk-only cells before destination
IO. It composes offline and live fragments without live entity/component creation.
One schema header describes the merged document; opaque offline component text
and external parent references remain intact. Unchanged disk-only sources are
still left untouched for same-path saves. Stand-ins use the existing isolated
render-only projection when merging live and offline content.

After successful publication, a partially populated live cell retains just its
offline residents in `mHeld` and stays outside `mLoaded`. Explicit/streamed loading
uses this fragment rather than duplicating already-live newcomers from disk.
Repeated saves, unloading the live portion and play-state snapshots preserve that
fragment. A pending read for a merged cell is cancelled at publication so it
cannot activate a superseded fragment. Partial-cell stand-ins project only offline
geometry through an ordinary transient ModelMesh, whose existing lifecycle owns
the mesh; already-live geometry continues drawing once.

An in-place merge retains raw source-cell bytes before writes and restores them
on a reported failure after replacement. This prevents duplicate live IDs from
poisoning retry. Restoration errors report the affected path. This is deliberately
**limited source-cell rollback**, not whole-world rollback: other changed cells,
stand-ins, emptied-cell deletions and Save As output can still be partially written.
Process termination can interrupt publication or restoration. No journal, crash
recovery, source-race protection or power-loss guarantee is added.

This prepares cell text, not a complete immutable world save plan: geometry and
assets are still resolved later. All prepared text and merge-source backups are
held in memory; no large-world memory/performance claim. Folder movement does not
yet reassign offline objects between cell keys or immediately invalidate existing
previews. Global cross-cell identity/reference validation and automatic orphan
repair remain pending. No format/revision change, managed API, ABI, authored
physics component, pose ownership/coordinator or D3c gameplay callback is added.

## Verification

Linux x64 Debug/JIT packed only; commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline ancestry | Clean intended branch/checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Final full engine build](offline-merges/engine-build.txt) PASS; 731 regenerated bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](offline-merges/scene-test.txt) PASS, including new `D3b offline-merges RESULT PASS` and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](offline-merges/baseline-headless.txt) PASS |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](offline-merges/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](offline-merges/exporter-build.txt) PASS; existing tools/dotnet_sdk.py SDK selection |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](offline-merges/export-packed.txt) PASS; [exact command](offline-merges/export-command.txt), [output](offline-merges/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](offline-merges/packed-scene-test.txt) and [baseline](offline-merges/packed-baseline.txt) PASS |
| Runtime assertions, tracked fixture/source preservation, ancestry, evidence links and whitespace | [Verification](offline-merges/verification.txt) PASS |

New tests cover held and disk-only residents with Rigidbody and mesh components,
schema 1, a parent folder, shifted origin, a live newcomer from another cell,
same-path and Save As stand-in write failures, exact merge-source restoration,
retry, unchanged live serialized data/identity/IDs/counters/physics-component
membership, repeat save without duplication, vacated-cell retirement, offline-only
preview geometry and transient mesh teardown, saved state restoration, partial
unload, explicit activation, held edits and parent identity, geometry comparison
against activation and reopen with canonical world coordinates. Header composition
also tests legacy promotion and opaque component text. Live physics *components*
remain absent for offline residents; this is not an authored mixed-owner solver
test. Maximum new activation/projection vertex difference is 7.6293945e-06 metres,
below the existing 0.0001-metre tolerance.

The [initial build](offline-merges/engine-build-initial.txt) failed on a test-local
Beef output variable inside a short-circuit expression; explicit declarations
resolved it in one targeted correction, along with an added shadow warning.
The [intermediate build](offline-merges/engine-build-intermediate.txt) passed.
[Initial runtime](offline-merges/scene-test-initial.txt) failed two old assertions
expecting save to activate the cell. Updated them to require no activation on save
and exactly one activation on explicit load. New merge assertions already passed.
The [expectation build](offline-merges/engine-build-expectations.txt),
[preview build](offline-merges/engine-build-preview.txt) and
[preview tests](offline-merges/scene-test-preview.txt) passed before the final
unchanged-disk-source write optimization. Final build/runtime checks above passed.
Expected refusal diagnostics and existing warnings remain. Real combined Rapier3D
gates SKIP because its archive is absent. Native sources unchanged, so native
sanitizer suites were not repeated. No interactive editor, new loose export,
NativeAOT, replay/networking, actual combined Rapier3D or non-Linux pass claimed.
Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Finish an immutable whole-world preparation/staging/publication plan, including
   stand-in bytes and every loaded/held/unloaded document. Add whole-world rollback,
   interruption-safe recovery, cleanup and source-race protection. Current rollback
   protects only replaced in-place merge source cells. Test failed restoration,
   failures after emptied-cell deletion, process termination and recovery. Preserve
   partial-cell offline fragments and test background partial activation/cancellation
   and runtime save/unload transitions. Do not repeat completed no-activation merge,
   saved-origin or save-time stand-in work.
2. Define offline cell reassignment after folder movement and immediate preview
   invalidation before saving, including partial-cell previews and changes to their
   live/offline composition. Missing/deleted-parent refusal and persistent-folder
   reparenting are already covered. Automatic orphan repair and global cross-cell
   identity/reference validation remain unimplemented.
3. Finish minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered/idempotent migrations in
   [minimum-engine.md](minimum-engine.md), before authored owner persistence.
   Revision 1 still does not advertise ownership semantics.
4. Dedicated ECS Rigidbody2D/Collider2D/Joint2D authoring/state, registration/queries,
   lifecycle, filters/mappings/validation and persistence beside 3D components.
   Connect joint controls, public degree conversion and break forces. Persist shared
   owner policy/default/validation; install Scene capture/prepare/solve/readback/final
   follower refresh and single commit. Scene still solves worlds separately;
   TransformData has no owner policy.
5. Resolve listener/material/recontact policy, follower waking/cache refresh,
   provider recovery and Rapier3D support or explicit mixed-owner rejection. Test
   same-GameObject dual-body teleports, parenting, off-plane pose, transitions and
   follower joints. Complete common-pattern C# APIs, debug draw/errors, dimension-local
   GameObject contacts/queries, bindings, scene/prefab/project persistence and full
   authored-feature host/standalone mixed-world conformance. D3c stays separate;
   prior checkpoints retain detailed ownership/replay requirements.

D3b stays unchecked with identical wording; no other item started. Full binding
generation precedes Player compilation on resume.

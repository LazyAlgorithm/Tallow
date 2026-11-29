# D3b1b checkpoint: offline reassignment, preview invalidation and source races

Verified portion, 2026-11-29. **D3b1 remains open (split into D3b1a-D3b1c).**
Worked in the registered source worktree `/home/zerker24/GitWorktrees/tallow-dev`
on `dev` at `4039c45c` (the [whole-world save transaction](world-save-transaction.md)).
Read this item's generated context, `ARCHITECTURE.md`, [source changes](source-changes.md),
[world save IO](world-save-io.md) and [offline merges](offline-merges.md). No other
plan item started; the separate dirty `tallow-dev` checkout and the source/compiler/
Rapier worktrees were not modified.

## Change and boundary

### Offline reassignment through moved folders

An always-loaded folder can move while its residents are offline (held in the
editor, or only on disk). Their saved local coordinates are relative to that
folder, so the cell each one belongs to changes without any entity being touched.
`WorldStreamer.SaveWorld` now projects every offline source document - held text
and disk-only cells alike - through the current always-loaded folder hierarchy
before composing destinations (`ReassignOffline`):

- The projection uses the existing isolated stand-in path (`CopyStandInFolders`,
  `SceneSerializer.CanLoadCell`, `LoadStandInObjects`, `Units`). It creates no
  live components, scripts, physics or ids, and never calls `LoadNow`.
- Each top-level unit's canonical world pose (cell roots are stored relative to
  `Origin`) selects its current cell key. A document whose units all remain in
  its saved cell keeps its exact source bytes, including legacy formatting.
  Otherwise its per-object blocks are regrouped by unit and subtree; the version
  header is rebuilt once per destination and the source cell header is
  informational.
- Reassigned output keys can be cells the world did not know, and source keys can
  become empty. Prepared cell text, stand-ins, the `streamcell` list, emptied-cell
  deletion, held/loaded bookkeeping and pending-request cancellation all follow
  the new keys. Reassigned destinations pass the same directory/future-format
  refusal as known cells before the transaction starts.
- A partially live cell keeps its live units where they are and moves only the
  offline fragment; after publication the offline half is retained as held text
  when the destination is still partial, otherwise the disk document is
  authoritative again.
- A document with no external folder parent is world-anchored and cannot move
  through a folder; it takes the byte-exact fast path. A document the projection
  cannot cover (a cell holding objects that no longer stream, for example) keeps
  its whole saved cell rather than splitting.

Reassignment happens during save, not on every transform change. Nothing is
written and no membership changes until a save. Global cross-cell identity
validation and automatic orphan repair remain absent, as does scanning for cell
files the main document no longer lists.

### Immediate preview invalidation

`WorldStreamer.InvalidatePreviews(scene)` handles the visual side at the moment a
folder moves: it marks every known cell stale, drops the cached stand-ins and
rebuilds the visible ones through the current folder pose and authoritative
held/disk text. Rebuilt previews use ordinary transient `ModelMesh` ownership;
partial cells still project only offline geometry. Stale cells stay projected
from text until a successful save regenerates their stand-in files. The editor
calls it when a folder's Inspector transform changes or a folder is dragged to a
new parent; scripts and other callers can invoke it explicitly. Cells without a
visible stand-in are marked and projected when next shown.

### Real asset-dependent completion and source races

Background cell completion always waited on an `AssetLoader.Batch`, but prior
coverage deferred activation with a hand-made unadopted job - a readiness seam,
not decoding. The tests now reference a real `.tmesh` in the cell; the batch
holds completion until the loader thread has built the mesh and main-thread
adoption has run. The six source-change modes run against that decode window, and
two new races use it:

- A save publishes a merged cell while the request waits; the save cancels the
  superseded request, keeps a partial live/offline composition, and a fresh
  request activates both halves exactly once.
- A thread rewrites the same cell throughout the decode while the authoritative
  source changes before adoption. The captured text never matches, so stale
  activation is refused; the current bytes remain and one fresh request loads the
  final document exactly once.

The test helper waits on the read flag instead of joining the read thread twice:
once such a thread has been joined its pthread id can be reused by a newly started
asset thread, and a second join would block on that unrelated thread.

This is still not a cross-process lock or conflict detector: an external writer
can change a file after the comparison, and the last successful save wins. The
tests simulate an external writer with a thread in the same process, not a second
process. Real GPU upload/adoption cost, packed-asset decoding, large-world
memory/performance and frame-time guarantees are not claimed. No schema, data
revision, binding ABI, native code, physics owner field, authored ECS component,
coordinator or D3c callback was added.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [offline-reassignment/](offline-reassignment/).

| Command from the worktree | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git diff --check` | Intended branch, no generated leftovers, whitespace PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full native/Beef/managed/language-service build](offline-reassignment/engine-build.txt) PASS; 739 generated bindings at ABI `4600cc108391b7e5`, no tracked generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](offline-reassignment/scene-test.txt) PASS: 64 `RESULT PASS`, no `FAIL`, including new `D3b offline-reassignment`, `D3b source-races` and the real-asset `D3b source-changes`, plus every prior D3b/D3a gate including `D3b world-save-transaction`. The process then exits 133: the pre-existing Debug static-teardown `SIGTRAP` in `Assets::__BfStaticDtor` after the last PASS ([stack](offline-reassignment/shutdown-trap-stack.txt)); the same trap follows the unmodified `28a00ff3` binary in the [prior checkpoint](world-save-transaction.md) |
| Same launcher/project `--headless --frames 9000` | [3D baseline](offline-reassignment/baseline-headless.txt) PASS, unchanged |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](offline-reassignment/exporter-build.txt) PASS |
| Explicit PASS/no-FAIL assertions, fixture restoration, ancestry and whitespace | [Verification](offline-reassignment/verification.txt) PASS |

New serializer tests cover held, disk-only and partially live cells whose
residents move between cells when their folder moves: immediate preview geometry
follows the folder (vertex delta below 0.0001 m) before any save; the save removes
the emptied source, writes the new cell and main document, activates nothing and
leaves counters/ids unchanged; reopen activates each resident once at the new
canonical pose with its external parent intact. The partial case keeps the live
newcomer in its old cell and opens both cells without duplication. The source-race
tests use a real `.tmesh` decoded by `AssetLoader`; an actual process kill is not
simulated. The Debug static-teardown `SIGTRAP` recorded before for the unmodified
`28a00ff3` binary follows the last PASS here too
([stack](offline-reassignment/shutdown-trap-stack.txt)); it occurs after every
assertion, is not a test result, and remains unfixed.

## Exact remaining work

1. D3b1c: minimum-revision activation, transactional project metadata, selected-
   engine/player compatibility and ordered/idempotent migrations before owner
   fields; see [minimum engine](minimum-engine.md).
2. Global cross-cell identity/reference validation, automatic orphan repair and
   detection of unlisted cell files. Reassignment only follows external folder
   parents; a cell whose objects no longer stream keeps its saved cell.
3. Dedicated ECS Rigidbody2D/Collider2D/Joint2D authoring/lifecycle and persistence,
   owner policy, Scene single pose commit and the effective follower coordinator;
   see the prior checkpoint lists.
4. Listener/material/recontact policy, follower waking/cache refresh and provider
   recovery; authored mixed-owner and standalone conformance. D3c callbacks remain
   separate.

D3b stays unchecked with identical checklist wording. No other item started.

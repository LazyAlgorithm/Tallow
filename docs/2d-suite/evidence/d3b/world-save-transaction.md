# D3b1a checkpoint: whole-world streamed save transaction

Verified portion, 2026-11-29. **D3b1 remains open (split into D3b1a-D3b1c).**
Worked in the registered source worktree `/home/zerker24/GitWorktrees/tallow-dev`
on `dev` at `28a00ff3` (the D3b persistence prerequisites). Read this item's
generated context, `ARCHITECTURE.md`, [joint live controls](joint-live-controls.md),
[source changes](source-changes.md), [world save IO](world-save-io.md) and
[atomic scene save](atomic-scene-save.md). No other plan item started; the
separate dirty `tallow-dev` checkout and the source/compiler/Rapier worktrees were
not modified.

## Change and boundary

A streamed-world save previously wrote each cell, stand-in and the main document
as independent atomic replacements. A later IO failure left earlier replacements
and deletions in place, and a killed process could leave a torn world. Saves now
run as one whole-world transaction (`Engine/src/Scene/WorldSaveTransaction.bf`):

- The main document and every cell text are prepared in memory before any
  destination IO, as before. The main text (always-loaded objects, `nextid` and
  the complete `streamcell` list) is now built before the transaction too.
- Every destination the save can write or remove (main document, each written
  cell, every regenerated stand-in, and emptied-cell files) is copied to a
  private `<main>.tallow-save-backup-<tick>-<attempt>` folder. Files that did not
  exist are recorded as absent.
- A `prepared` journal is atomically replaced beside the main document before the
  first destination change. It records the backup folder, destination folder,
  whether the folder existed, and each destination with its prior presence.
- Cell, stand-in and main writes keep their existing per-document atomic
  replacement, order and error reporting. Any failure restores every destination
  from the backup, removes files that did not exist, removes a folder this save
  created when it is empty, and deletes the journal and backups. A restoration
  failure keeps both for a later retry and reports it.
- After every document is written, the journal is atomically rewritten as
  `committed`; only then are the backups discarded. A save interrupted before the
  commit marker rolls back, including its main document; one interrupted after it
  keeps the published world and only cleans up.
- Recovery runs before the main document is read (`SceneSerializer.LoadFromFile`,
  `SceneManager.LoadAdditive`, `SceneManager.ApplyPending`, background scene
  reads) and before save preflight (`WorldStreamer.CanSave`). Unreferenced backup
  folders left before a journal existed are removed. A malformed journal refuses
  the read/save and is retained.

This is not a cross-process lock or conflict detection. Concurrent writers can
still interleave: the last successful rename wins and a save publishes the
snapshot it prepared. The backup folder name uses tick + attempt; two processes
saving the same world at the same tick could collide. Directory/power-loss
durability is still not promised (the native atomic helper does not fsync the
directory), and a killed process can still leave `.tallow-save-*` temporaries
from the individual atomic writes. In-place saves now also copy every written
cell/stand-in for rollback; unchanged disk-only cells are not copied or written.
No schema, data revision, binding ABI, physics owner field, authored ECS
component, coordinator or D3c callback was added.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [world-save-transaction/](world-save-transaction/).

| Command from the worktree | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git diff --check` | Intended branch, no untracked generated leftovers after cleanup, whitespace PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full native/Beef/managed/language-service build](world-save-transaction/engine-build.txt) PASS; 739 generated bindings at ABI `4600cc108391b7e5`, no tracked generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](world-save-transaction/scene-test.txt) PASS: 62 `RESULT PASS`, no `FAIL`, including new `D3b world-save-transaction RESULT PASS` and every prior D3b/D3a gate |
| Same, five immediate reruns | All stdout identical (62 PASS, no FAIL); exit code was 0 on the recorded run. A pre-existing Debug shutdown `SIGTRAP` in `Assets`' static mesh destruction occasionally follows the last PASS after output is complete; the unmodified `28a00ff3` binary reproduces it too ([baseline](world-save-transaction/baseline-shutdown-trap.txt), [transaction build](world-save-transaction/scene-test-shutdown-trap.txt)) |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](world-save-transaction/exporter-build.txt) PASS |
| Engine SDK gameplay build for the fixture (`Tallow.Build.dll --project tests/fixtures/2d-suite-baseline --engine-root .`) | [Gameplay build](world-save-transaction/gameplay-build.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [3D baseline](world-save-transaction/baseline-headless.txt) PASS, unchanged y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |

New real-serializer tests in `WorldSavePreflightTest.Transactions` cover: a
prepared journal with already-replaced files and a deleted peer rolling back every
destination and reopening; a committed journal keeping published documents while
discarding backups; a missing backup reporting failure and retaining the journal
and backup; orphan backup cleanup; and a real Save As whose final main rename is
blocked restoring the destination folder's previous cell and stand-in bytes,
removing documents the save created, retaining source bookkeeping, and succeeding
on retry with both cells reopened. Actual process termination is simulated by
constructing the documented journal/backup state rather than killing a process;
asset-dependent background completion and external-writer conflict detection are
not covered. Existing save/load, stand-in, hierarchy, merge, transition,
withdrawal and source-change gates all rerun.

Existing build warnings and expected refusal diagnostics remain. Native code is
unchanged, so native/sanitizer suites were not repeated. Player compilation,
packed export and packed gates were not rerun for this item (no binding or managed
API change; the item's check requires the source build and host conformance).
Interactive editor, managed authoring, NativeAOT, replay/networking and non-Linux
remain unverified. Full supported matrix stays D13a.

## Exact remaining work (D3b1 split)

D3b1 could not fit one session: its group-1 text covers three previously separate
persistence workstreams. It is split in the Desktop plan into:

1. **D3b1a** (this checkpoint) — whole-world save staging, publication, rollback,
   crash recovery and cleanup. Done; the external-writer window and actual
   asset-dependent completion remain with D3b1b.
2. **D3b1b** — offline reassignment after folder movement and immediate preview
   invalidation, including partial live/offline composition; actual
   asset-dependent background completion and source-writer race coverage beyond
   the readiness seam.
3. **D3b1c** — minimum-revision activation, transactional project metadata,
   selected-engine/player compatibility and ordered/idempotent migrations before
   owner fields (see [minimum engine](minimum-engine.md)).

Do not repeat verified whole-world save backup/rollback/recovery, stale-source
rejection, range withdrawal, partial transitions, no-activation merges, hierarchy,
save-time stand-ins or origin tests. D3b1 remains unchecked overall.

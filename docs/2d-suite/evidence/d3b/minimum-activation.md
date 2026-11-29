# D3b1c checkpoint: minimum-revision activation and transactional project metadata

Verified portion, 2026-11-29. **D3b remains open (D3b1 has been split into
D3b1a-D3b1c; D3b1a and D3b1b are done).** Worked in the registered source
worktree `/home/zerker24/GitWorktrees/tallow-dev` on `dev` at `d7687881` after
the [offline-reassignment checkpoint](offline-reassignment.md). Read the generated
context, `ARCHITECTURE.md`, [minimum-engine.md](minimum-engine.md),
[atomic-scene-save.md](atomic-scene-save.md) and [world-save-transaction.md](world-save-transaction.md).
The separate dirty checkout and the compiler/Rapier worktrees were not modified.
No other plan item started.

## Change and boundaries

The [minimum-engine checkpoint](minimum-engine.md) made
`minimumEngineDataVersion` an opt-in executing-tool gate: projects and exported
manifests declaring revision N refuse to open/build/run on an engine supporting
less than N, and project settings never lower an existing floor. It did not
automatically raise a project requirement when new semantics were saved,
publish project metadata atomically, attest a different selected engine root or
precompiled player, or run shared migrations. This checkpoint adds those pieces.

- **Activation before persistence.** `SceneSerializer.SaveToFile` (non-streamed
  scenes), `Prefab.Save` and `WorldStreaming.SaveWorld` compute the data revision
  of every document they are about to write (`format 1 0` is revision 1;
  unversioned content is revision 0). A streamed world takes the maximum over
  its main document and every prepared cell before any destination changes.
  Revision 0 needs no metadata and writes nothing.
- **Transactional project metadata.** `Engine/src/Core/ProjectMetadata.bf` binds
  the editor's loaded project. Raising the floor rewrites only the single
  `minimumEngineDataVersion` line in `project.tallow`, preserving every other
  byte, with the shared native atomic replacement (`Engine/src/Core/AtomicFile.bf`,
  now also used by `SceneDocumentFile` and `Project.Save`). The write is
  raise-only and idempotent: an already sufficient floor is not rewritten. If
  the document write the activation prepared for fails, the previous floor is
  restored atomically; a floor another writer raised in the meantime is retained
  and reported. A future or malformed existing declaration refuses activation
  without changing the file.
- **Selected-engine/player attestation.** Before raising the floor,
  `ProjectMetadata.Attest` resolves the project's `engine` path (relative paths
  and `..` included) and reads the revision that engine implements: a source
  checkout's `public const uint32 Current = N` in `EngineDataVersion.bf`, or a
  package's optional `data_revision` in `tallow-version.json` (missing means
  legacy zero; `tools/package_engine.py` now writes it from the source constant).
  A source checkout's precompiled player for this machine is attested by its
  build log: the log must be at least as new as the revision-defining source;
  missing logs or a stale player refuse. A package's manifest covers the player
  it ships. No engine path means the running engine, which is already checked.
- **Export attestation.** `Tallow.Build export` attests the selected engine root
  and the precompiled player it is about to ship before staging, with the same
  source/manifest rules.
- **Ordered/idempotent migrations.** `Engine/src/Scene/SceneMigrations.bf` is the
  shared migration gate for scene, prefab, additive, streamed and undo/hot-reload
  reads: `SceneFormat.Accept` refuses a document newer than this build and runs
  the registered chain. Steps run in ascending order, must advance exactly one
  revision, are refused on duplicates/gaps, and a failing step restores the
  caller's text. Revision 1 adds only the `format 1 0` envelope, so 0 -> 1
  rewrites nothing; the chain is empty until a later revision changes document
  semantics (owner fields remain unimplemented).
- `Project.Load` binds the accepted document (and `Project.Save` rebinds it);
  `ProjectDataVersionTest` unbinds after its temp project. The editor's real
  project therefore gates subsequent scene/prefab saves.

This is single-file power-loss atomicity, not a two-file journal: a process
killed between publishing the raised floor and writing the document can leave a
raised floor with no new document, which is conservative (never a lowered or
torn floor). Directory metadata is not fsynced. Concurrent projects/writers keep
last-successful-rename semantics; the restore path refuses to lower a floor that
changed under it. A source checkout's player attestation compares build-log and
source modification times; it is a staleness check, not a cryptographic
provenance claim. Revision 1 still does not advertise ownership: no owner field,
authored ECS body persistence, pose coordinator, schema/ABI change or D3c
callback was added. Only Linux x64 Debug/JIT was executed in this checkpoint.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [minimum-activation/](minimum-activation/).
Raw-log trailing whitespace normalized.

| Command from the worktree | Result/evidence |
|---|---|
| `git status --short --branch`; `git diff --check` | Intended branch, whitespace PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full native/Beef/managed/language-service build](minimum-activation/engine-build.txt) PASS; 739 generated bindings at ABI `4600cc108391b7e5`, no tracked generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](minimum-activation/scene-test.txt) PASS: 66 `RESULT PASS`, no `FAIL`, including new `D3b project-metadata` and `D3b scene-migrations` and every prior D3b/D3a gate. A pre-existing Debug static-teardown fault after the final PASS leaves exit 133/139; [gdb backtrace](minimum-activation/shutdown-trap-backtrace.txt) frees statics in `AssetLoader::__BfStaticDtor` after every test has passed |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](minimum-activation/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` and the Release build | [Debug player](minimum-activation/player-build-debug.txt), [Release player](minimum-activation/player-build-release.txt) PASS; refreshed after the Engine change so the precompiled player is not stale |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](minimum-activation/exporter-build.txt) PASS |
| Export of the fixture to a fresh folder with `--config Debug --csharp-runtime jit` | [Packed export](minimum-activation/export-packed.txt) PASS; [destination](minimum-activation/export-output.txt) |
| In the export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](minimum-activation/packed-scene-test.txt) 65 PASS/no FAIL (the precompiled game has no editor project test); [packed baseline](minimum-activation/packed-baseline.txt) PASS |
| Export with a fake selected engine whose `EngineDataVersion.Current` is 0 | [Refused](minimum-activation/attestation-engine.txt) with the required/supported revisions before staging |
| Export with a fake source player built before `EngineDataVersion.bf` | [Refused](minimum-activation/attestation-player.txt) as predating the engine's data revision |
| `python3 tools/test_engine_data_version.py --player "$PWD/Player/build/Debug_Linux64/TallowPlayer/TallowPlayer"` | [16/16 command cases](minimum-activation/engine-data-tests.txt) PASS plus packed future/duplicate refusal; all files and directories unchanged |

`ProjectMetadataTest` covers, with real files and saves: raising a legacy
project's floor byte-exactly, idempotent repeat, restore after a failed save,
future/malformed refusal without rewriting, an older selected source engine and
an unadvertised package refusing, a package advertising `data_revision = 1`
activating, a stale/fresh source player, a versioned scene save activating
revision 1, a legacy save publishing nothing, and a versioned save into a
missing folder restoring the floor and leaving the scene path unset.
`SceneMigrationsTest` covers ordered execution, idempotent target-revision
reads, duplicate/gap/missing-continuation refusal with text restoration, a
failing step's restoration and the load-path gate.
`ProjectDataVersionTest` additionally asserts that a real `Project.Load` binds
the document and that opening/binding never lowers its floor. The existing
minimum-engine parser, save/reopen, export and runtime refusal gates rerun.
Expected refusal/format/save/Missing2D diagnostics remain. Rapier3D runtime
gates still SKIP because its archive is absent. No compiler/runtime fixes were
needed beyond test-read accumulation.

## Exact remaining work

1. D3b still persists no owner semantics: add the owner field and authored
   physics data only behind a new data revision and registered migration, with
   scene/prefab/hot-reload round trips and interrupted-save evidence. Revision 1
   must not be reused to advertise unfinished ownership.
2. Transactions remain single-document + floor publication, not a journal across
   `project.tallow` and a streamed world; a killed process can leave a raised
   floor (conservative). Streamed-world project-metadata participation rides the
   existing whole-world transaction's failure defer rather than a new journal.
3. A packaged engine's `data_revision` must stay synchronized with the source
   constant; project locks and `tallow-version.json` do not yet carry it, so
   cross-build resolution still relies on the selected engine/manifest check.
4. Dedicated ECS Rigidbody2D/Collider2D/Joint2D lifecycle/persistence,
   Scene capture/prepare/solve/readback/follower refresh and a single pose commit,
   listener/material/recontact policy and same-GameObject dual-body conformance
   remain in D3b2-D3b5 and later. No interactive editor, interactive player
   rebuild, NativeAOT, replay/networking, combined real Rapier3D or non-Linux
   pass is claimed. Full supported build/execution matrix remains D13a. D3b stays
   unchecked; no other item started.

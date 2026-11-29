# D3b checkpoint: streamed save IO failures and deferred bookkeeping

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `75eec8f3613c17ea22ed8e8bae708183b457b79a`, the
[world preflight checkpoint](world-save-preflight.md). Read the Desktop roadmap,
source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and persistence
prerequisites. Reviewed baseline `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`
ancestry verified. No setup needed; source/compiler/Rapier worktrees intact.

## Change and boundaries

Streamed saves now report failed cell-folder creation, cell/stand-in writes,
Save As copies, optional stand-in removal and emptied-cell deletion. Every written
cell, held fragment, copied document and generated stand-in uses the existing
atomic single-file helper. Copies preserve raw bytes, including BOM, CRLF and NUL.
A missing optional unloaded stand-in removes stale Save As output; a directory
at the source or destination is an error. Successful stand-in replacement/removal
invalidates the asset cache.

`SaveWorld` now writes the main document after its dependent IO and publishes
folder/cell/loaded/held bookkeeping only after the main file succeeds.
`SceneSerializer.SaveToFile` no longer writes a streamed main file a second time;
it sets Scene.Path after SaveWorld succeeds. Held text and the original source
folder survive a failed main replacement, allowing a retry to locate unloaded
cells. No schema, data revision, binding ABI, physics owner field, authored ECS
component, coordinator or D3c callback was added.

**This is not a multi-file transaction.** Prior successful cell/stand-in writes
and deletions remain on disk if later IO fails. Main-file-last publication cannot
protect an existing main document against already changed cells. Successful
moved-into-cell merges before IO can still alter the live scene/membership even
when a later operation fails. Preflight is not a lock; concurrent source changes
can race it. Interrupted saves still lack recovery/rollback across files and
new folders may remain after failure. Individual atomic replacement retains its
existing limits (no directory fsync/power-loss durability; interrupted temporary
files can remain). Copy reads buffer one document at a time. Held-cell stand-ins
still need regeneration from held content; existing held Save As behavior does
not copy/regenerate them. Do not treat this checkpoint as closing persistence
prerequisites for ownership.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless noted.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Intended clean registered checkpoint and ancestry PASS |
| `python3 tools/test_atomic_scene_save.py`; same with `--sanitize` | [Native](world-save-io/native-test.txt) and [Clang ASan/UBSan/leak](world-save-io/native-sanitize.txt) tests PASS, C11 warnings-as-errors |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial](world-save-io/engine-build.txt) and [final](world-save-io/engine-build-final.txt) full native/Beef/managed/language-service builds PASS; regenerated 731 bindings at ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Initial test failure](world-save-io/scene-test-initial.txt), then [corrected/expanded final](world-save-io/scene-test-final.txt) PASS, including `D3b world-save-io RESULT PASS`, previous D3b gates and D3a |
| Same launcher/project, `--headless --frames 9000` | [Unchanged baseline](world-save-io/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](world-save-io/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](world-save-io/exporter-build.txt) PASS; existing tools/dotnet_sdk.py selects engine SDK |
| Engine-SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](world-save-io/export-packed.txt) PASS; exact command in log and [destination](world-save-io/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](world-save-io/packed-scene-test.txt) and [baseline](world-save-io/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions, fixture bytes, source fingerprint, ancestry, diff and evidence links | [Verification](world-save-io/verification.txt) PASS |

New real serializer tests cover blocked cell-folder creation; stand-in deletion
and generated mesh replacement onto directories; successful generated stand-in
retry; final main-file rename failure with held/unloaded cells; failed optional
stand-in source reads; byte-exact copies; missing optional assets clearing stale
output; emptied-cell deletion failure; and successful retries/reopen. Refusals
compare serialized scene, path/folder, next ID, cell/loaded/held membership,
held bytes, origin and counters for fixtures without moved-cell merges. Tests
explicitly do not assert whole-world disk rollback.

The first host run failed five assertions because Beef File.Delete can remove an
empty directory. Added explicit directory rejection (and explicit file conflict
checking for folder creation), then expanded generated-mesh coverage; final run
passed. Both full builds passed; no compiler fixes were needed. Expected refusal
diagnostics and existing build warnings remain. Actual Rapier3D combined runtime
gates SKIP because its archive is absent. No new loose export, interactive editor,
NativeAOT, replay/networking, complete authored/mixed-owner or non-Linux pass is
claimed. Full supported build/execution matrix remains at D13a.

## Exact remaining work

1. Finish streamed-world transactions: prepare complete loaded/held/unloaded and
   stand-in bytes without live merges/mutations; regenerate held stand-ins; stage
   and publish all documents with interruption-safe recovery/rollback for Save and
   Save As. Test partial write/copy/delete/rename failure and killed-process recovery
   across the complete world, including moved-object merges and folder cleanup.
   Reported IO failures and deferred save bookkeeping here do not meet that gate.
2. Finish minimum-revision activation for new semantics, atomic project metadata
   publication, selected-engine/player compatibility and ordered migrations from
   [minimum-engine.md](minimum-engine.md). Revision 1 does not cover ownership.
3. Implement dedicated ECS Rigidbody2D/Collider2D/Joint2D authoring/lifecycle and
   persistence, owner policy/default/validation, Scene single pose commit and
   effective follower coordinator, plus provider failure handling. Scene still
   solves worlds separately; TransformData has no owner policy.
4. Resolve listener/material/recontact policy and follower waking/cache refresh;
   run real same-GameObject dual-body teleport, parenting, off-plane, ownership
   transition and joint conformance. Finish dimension-local GameObject mappings,
   common-pattern managed APIs/debug draw/errors, regenerate bindings, test project/
   prefab persistence and standalone mixed-world delivery. Detailed earlier feature
   gaps remain in minimum-engine.md; D3c gameplay callbacks remain separate.

D3b stays unchecked with identical checklist wording. No other item started.
Finish full binding generation before compiling Player on resume.

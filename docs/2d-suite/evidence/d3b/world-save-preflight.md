# D3b checkpoint: streamed-world save preflight and retained held cells

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `91bc9a4fb7aa6b2ec76a5387c7eb51d3eff0c5a8`, the
[minimum-engine checkpoint](minimum-engine.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and
[atomic-save prerequisites](atomic-scene-save.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified; no setup needed.
Source/compiler/Rapier worktrees remain intact.

## Change and boundaries

`WorldStreamer.CanSave` preflights the complete cell footprint before
`OnBeforeSave`, loading moved-into cells, folder/membership changes or writes.
It checks held fragments, required unloaded source documents (including missing
or unreadable sources), and every destination cell that will be written, copied
or deleted. Future major/minor or malformed/duplicate format headers refuse the
whole save. A directory in place of a destination cell and embedded NUL in the
save path also refuse. Save As checks the unloaded source as well as the target;
a newer cell cannot be silently copied into an editable old-format world.

The serializer reports failure without publishing the main file when preflight
fails. `SaveWorld` repeats preflight after callbacks and reports failed synchronous
cell merges. `LoadNow` now reports success/failure, retaining held text and pending
reads until successful activation. Both synchronous and background activation
consume held text only after the fragment is accepted and instantiated. A rejected
fragment stays available for correction/retry instead of being silently discarded.
No public managed API, binding ABI, scene schema or minimum revision change.

This is **read-only save preflight and retained failed-load input**, not a
multi-file save transaction. There is still no protection against another writer
changing a source/destination after preflight. A valid save can still partially
write cells/stand-ins, ignore IO errors, or mutate membership/folder before a
later failure. Earlier successful cell merges are not rolled back if a later
merge fails. The main document uses the existing atomic single-file helper; this
checkpoint does not extend that guarantee to a world. Repeated preflight scans
unloaded cell text twice on normal saves; staged transaction planning should
replace this with validated snapshots and a publication protocol. Held fragments
with unsupported schemas remain blocked until a compatible reader handles them;
no migration or preservation of arbitrary unknown known-component fields is claimed.

No authored planar components, saved pose owner, Scene coordinator, Transform
writes, public managed physics surface or D3c callbacks added.

## Verification

Linux x64 Debug/JIT packed only; commands from suite root unless noted. No native
provider change, so native sanitizer tests were not repeated. No build or runtime
failure occurred. Existing warnings and expected refusal diagnostics remain.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Intended clean registered checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial](world-save-preflight/engine-build.txt) and [final](world-save-preflight/engine-build-final.txt) native/Beef/managed/language-service builds PASS; regenerated 731 bindings at ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Initial](world-save-preflight/scene-test.txt) and [expanded final](world-save-preflight/scene-test-final.txt) host gates PASS, including `D3b world-save-preflight RESULT PASS` and all previous D3b/D3a gates |
| Same launcher/project, `--headless --frames 9000` | [Unchanged D1 baseline](world-save-preflight/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Initial](world-save-preflight/player-build.txt) and [final](world-save-preflight/player-build-final.txt) Player builds PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](world-save-preflight/exporter-build.txt) PASS; SDK selected by importing existing `tools/dotnet_sdk.py` |
| Engine-SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](world-save-preflight/export-packed.txt) PASS; [exact destination](world-save-preflight/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](world-save-preflight/packed-scene-test.txt) and [packed baseline](world-save-preflight/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions; fixture bytes; source fingerprint; ancestry; diff and Markdown-link checks | [Verification](world-save-preflight/verification.txt) PASS |

Real serializer tests cover two cells (including negative coordinates), loaded
future major/minor/malformed/duplicate rejection, deletion protection for emptied
loaded cells, Save As target conflicts and directory destinations, missing/newer
unloaded sources, moved-into unloaded cells, and no new Save As file/folder on
refusal. They compare exact main/cell/peer/stand-in bytes, serialized scene,
next ID, folder/path, loaded/held membership, held bytes,
origin and counters. Synchronous and actual background rejection retain held
bytes; valid background retries consume only after activation. Successful save
merges existing unloaded contents with a moved object. Repeated loading is
idempotent. Successful Save As combines held/unloaded cells, reopens, and loads
both original object IDs. Both launcher and packed player run this gate.

Real combined Rapier3D gates explicitly SKIP because its archive is absent.
No complete authored/mixed-owner conformance, interactive editor, NativeAOT,
replay/networking, combined Rapier3D or non-Linux pass is claimed. No new loose
export run in this checkpoint. Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Complete the streamed-world transaction prerequisite: prepare all loaded/held/
   unloaded cell and stand-in bytes without live mutations, propagate every IO
   failure, publish the main document and dependent files with an interruption-safe
   protocol, roll back folder/membership and cell merges on failure, and test
   write/copy/delete/rename failures and interruption for Save and Save As.
   This checkpoint only closes format/source preflight and rejected held-load loss.
2. Finish minimum-revision activation with new semantics, atomic project metadata
   publication, selected-engine/player compatibility attestation/refusal and ordered
   shared migrations from [minimum-engine.md](minimum-engine.md). Revision 1 must
   not be reused to advertise unfinished owner semantics.
3. Implement that checkpoint's remaining authored ECS Rigidbody2D/Collider2D/Joint2D
   lifecycle/persistence, Scene single-pose-commit/effective-follower coordinator,
   owner policy/default/validation and provider failure handling. Scene still solves
   worlds separately; TransformData still has no owner field.
4. Resolve listener/material/recontact policy and follower endpoint waking/cache
   refresh; run actual same-GameObject dual-body teleports, parenting, off-plane,
   transition and joint conformance. Finish dimension-local GameObject mappings,
   common-pattern C# surface/debug draw/errors, regenerate bindings and test project/
   prefab persistence plus standalone mixed-world delivery. The detailed remaining
   feature list in minimum-engine.md still applies. D3c callbacks remain separate.

D3b stays unchecked with its checklist wording identical. No other item started.
Finish full binding generation before compiling Player on resume.

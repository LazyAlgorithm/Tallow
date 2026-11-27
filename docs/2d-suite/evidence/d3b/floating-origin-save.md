# D3b checkpoint: streamed floating-origin persistence

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `b83c2edfb0ef871878329dccc24387e1da4b8f8a`, the
[held stand-in checkpoint](held-standins.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and remaining-work lists.
Reviewed baseline ancestry verified; no setup needed. Source worktrees intact.

## Change and boundaries

Streamed main documents, loaded cells and held unloads serialize root positions
in absolute world coordinates (live scene position plus floating Origin).
Parented objects keep their local coordinates. This offset is applied during
serialization, without changing live transforms or running lifecycle methods.
Held root coordinates therefore stay valid when the origin changes again.
Activation subtracts the current origin once through the existing loader.
Stand-in baking now receives an explicit offset: current Origin for loaded
objects, zero for the isolated held projection whose roots are already absolute.
Always-loaded roots use the same normalization when the streamed main file saves.

No schema/revision, public managed API, ABI, authored physics component, owner
policy, coordinator or D3c callback added. Nonstreamed serialization, undo and
play snapshots retain their existing default zero offset. This does not repair
files previously saved with incorrect shifted coordinates. Floating-point
precision at very large offsets remains subject to the engine's float transforms.

Coverage is root-level cells with internal hierarchy and always-loaded roots.
Folder/external-parent stand-in projection and edits to external parents while
cells are held remain unresolved. Multi-file preparation, merge rollback and
interruption-safe publication remain unresolved; individual atomic replacement
still permits partial world changes after a later failure. This checkpoint does
not claim those transaction or general folder persistence gates pass.

## Verification

Linux x64 Debug/JIT packed only; commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](floating-origin-save/engine-build.txt) PASS; native/Beef/managed/language service, regenerated 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](floating-origin-save/scene-test.txt) PASS: `D3b floating-origin-save RESULT PASS` and prior D3b/D3a gates |
| Same launcher/project with `--headless --frames 9000` | [Baseline](floating-origin-save/baseline-headless.txt) PASS: y=0.4800, Ground, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](floating-origin-save/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](floating-origin-save/exporter-build.txt) PASS; SDK selected by existing tools/dotnet_sdk.py |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](floating-origin-save/export-packed.txt) PASS; [exact command](floating-origin-save/export-command.txt), [output](floating-origin-save/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](floating-origin-save/packed-scene-test.txt) and [baseline](floating-origin-save/packed-baseline.txt) PASS |
| PASS/no-FAIL/no-exception assertions, fixture bytes, source fingerprint, ancestry, diff and evidence links | [Verification](floating-origin-save/verification.txt) PASS |

New real serializer tests compare main, cell and stand-in bytes before/after a
loaded origin shift, hold after shifting, shift again before held Save As, reload
into the shifted scene, repeat hold/shift/activate without a disk save, save again,
and reopen at zero origin. Assertions cover all three position axes, original
IDs, nested scaled hierarchy/local child pose, always-loaded root pose and no
activation from held baking. No compile/runtime failures or corrective iterations.
Existing warnings and expected refusal diagnostics remain. Native source unchanged,
so native sanitizer tests were not repeated. Combined actual Rapier3D runtime
gates SKIP because its archive is absent. No new loose export, interactive editor,
NativeAOT, replay/networking, full authored/mixed-owner or non-Linux pass claimed.
Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Complete world save preparation without live moved-cell merges, including
   loaded/held/unloaded documents and stand-ins. Resolve folder/external-parent
   projection and movement while held; test transforms, visibility, references
   and save/reload there. Stage/publish the whole world with rollback and
   interruption-safe recovery for Save/Save As. Test partial writes/copies/
   deletes/renames, killed-process recovery, source races and cleanup.
2. Finish minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered/idempotent shared migrations
   described in [minimum-engine.md](minimum-engine.md). Revision 1 does not cover
   ownership. Finish these before persisting authored owner semantics.
3. Implement dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state, registration,
   same-entity queries, lifecycle, filters, mappings, validation and complete
   persistence. Connect existing joint controls, degree conversion and break
   forces. Add shared Transform owner policy/default/validation and the Scene
   capture/prepare/solve/readback/final follower refresh/single pose commit.
   Scene still solves worlds separately; TransformData has no owner policy.
4. Resolve listener/material/recontact policy, follower waking/cache refresh,
   provider recovery and Rapier3D support or explicit mixed-owner rejection.
   Run same-GameObject dual-body teleports, parenting, off-plane preservation,
   transitions and follower joints. Complete managed APIs, debug draw/errors,
   dimension-local GameObject contacts/queries, regenerate bindings, test
   scene/prefab/project persistence and standalone mixed-world conformance.
   [Minimum-engine remaining work](minimum-engine.md#exact-remaining-work) lists
   further ownership/replay details. D3c gameplay callbacks stay separate.

D3b stays unchecked with identical wording; no other item started. Finish full
binding generation before compiling Player on resume.

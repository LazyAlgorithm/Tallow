# D3b checkpoint: held-cell stand-in regeneration

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `2869c76f83bdb00a88228d2750814d50afc874e5`, the
[streamed IO checkpoint](world-save-io.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract. Reviewed-baseline
ancestry verified; no setup needed. Source/compiler/Rapier worktrees intact.

## Change and boundaries

Held editor cells now regenerate their stand-in mesh during Save and Save As.
An isolated nonplaying Scene loads only object hierarchy/active state, transforms
and saved `Tallow.MeshRenderer` components/fields. The normal serializer still
resolves the render fields and parent links. Other class/data/handle components
are excluded before creation, validation or reference resolution. The existing
stand-in baker handles mesh transforms, tint, inactive children and mesh-free
deletion. The original held text is written without reserializing this projection.
No held objects are activated in the live Scene, no loaded membership is added,
and failed stand-in replacement retains held text and the original source folder
for retry. No schema, minimum revision, public managed API, binding ABI, physics
owner, authored 2D component or coordinator changed.

This remains a sequence of individual atomic file replacements, **not a world
transaction**. Earlier cell/stand-in writes can survive a later failure; moved-cell
merges still mutate live state before publication. Power-loss recovery, rollback,
source races and folder cleanup remain pending. Coverage here uses root-level
streaming units, hierarchy entirely inside the cell, and zero floating origin.
Held coordinate normalization across origin changes and folder/external-parent
references still need implementation/verification alongside complete cell save/
reload semantics. Do not infer those passes from render projection equality.
Runtime-only meshes/parts/material overrides are not persisted by this change;
the projection uses only saved settings. This checkpoint closes the tested held
mesh omission, not every persistence prerequisite for authored ownership.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](held-standins/engine-build.txt) PASS; native/Beef/managed/language service, regenerated 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](held-standins/scene-test.txt) PASS: `D3b held-standins RESULT PASS` and prior D3b/D3a gates |
| Same launcher/project, `--headless --frames 9000` | [Unchanged baseline](held-standins/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](held-standins/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](held-standins/exporter-build.txt) PASS; existing tools/dotnet_sdk.py selects SDK |
| Engine-SDK exporter, `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export and exact command](held-standins/export-packed.txt) PASS; [destination](held-standins/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](held-standins/packed-scene-test.txt) and [baseline](held-standins/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions, fixture bytes, source fingerprint, ancestry, diff and evidence links | [Verification](held-standins/verification.txt) PASS |

New real serializer tests compare regenerated held mesh bytes with the loaded
reference, including nested translated/scaled hierarchy, tint and an inactive
child. Tests exclude Rigidbody creation, retain the exact held cell text, refuse
stand-in replacement onto a directory without live-state publication, retry over
stale destination bytes, reopen/show the stand-in, preserve object IDs and remove
stale geometry when a same-path held cell has no mesh. No compile or runtime
failure iterations. Expected refusal diagnostics and existing warnings remain.
Native source unchanged; sanitizer tests were not repeated. Actual combined
Rapier3D runtime gates SKIP because its archive is absent. No new loose export,
interactive editor, NativeAOT, replay/networking, full authored/mixed-owner or
non-Linux pass claimed. Full supported build/execution matrix stays at D13a.

## Exact remaining work

1. Complete world save preparation without live moved-cell merges, including all
   loaded/held/unloaded documents and stand-ins. Resolve cell coordinate semantics
   for floating-origin shifts while held and folder/external parents, and test
   those cases before claiming general held save/reopen support. Stage and publish
   the whole world with rollback and interruption-safe recovery for Save/Save As;
   test partial writes/copies/deletes/renames, killed-process recovery and cleanup.
2. Finish minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered migrations described in
   [minimum-engine.md](minimum-engine.md). Revision 1 does not cover ownership.
3. Implement dedicated ECS Rigidbody2D/Collider2D/Joint2D authoring, lifecycle and
   complete persistence. Add shared Transform owner policy/default/validation,
   Scene single pose commit/effective follower coordinator and provider recovery.
   Scene still solves worlds separately; TransformData has no owner policy.
4. Resolve listener/material/recontact policy and follower waking/cache refresh;
   run real same-GameObject dual-body teleports, parenting, off-plane preservation,
   owner transitions and joints. Finish dimension-local GameObject mappings,
   common-pattern managed APIs, debug draw/errors, regenerate bindings and test
   project/prefab persistence and standalone mixed-world delivery. Earlier feature
   gaps remain in minimum-engine.md; D3c gameplay callbacks stay separate.

D3b stays unchecked with identical checklist wording. No other item started.
Finish full binding generation before compiling Player on resume.

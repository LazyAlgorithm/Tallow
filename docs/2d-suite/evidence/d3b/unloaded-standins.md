# D3b checkpoint: unloaded-cell stand-in regeneration

Verified portion, 2026-11-27. **D3b remains open.** Resumed registered clean
`feature/2d-suite` at `05d3a361c5b2352a2bbb0f473891347557bb6eef` from
[held folders](held-folders.md). Read Desktop roadmap, source AGENTS.md, suite
ARCHITECTURE.md and accepted D2 contract. Reviewed baseline ancestry verified;
source worktrees intact.

## Change and boundaries

Save/Save As now regenerates stand-ins for disk-only cells from their authoritative
cell bytes and the current always-loaded folder hierarchy. It uses the same
isolated render-only projection as held cells, reading the cell through AssetPack.
No physics or scripts are created, no live IDs are consumed, and the cell remains
unloaded. Save As copies the original cell bytes; same-path saves leave those
bytes untouched. Source stand-ins are disposable caches and are never read or
copied. Missing meshes or inactive ancestors remove stale destination geometry.
After successful main publication, visible stand-in objects are retired so the
next streaming/editor update can display the updated cache at the current path.
Failed saves retain the original source path and disk-only membership for retry.

This closes save-time invalidation after folder pose/visibility edits. It does
not provide immediate invalidation before saving, cell reassignment after folder
movement, missing/deleted/reparented folder semantics, whole-world transaction
preparation/rollback or interruption recovery. Every disk-only cell is projected
on each save: no incremental bake optimization or large-world performance claim.
Individual file writes remain atomic; earlier writes can succeed before a later
failure. Source races and failed-save disk rollback remain pending.

No schema, data revision, ABI, public managed API, authored physics component,
pose policy, Scene coordinator or D3c callback added.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended branch/checkpoint and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full engine build](unloaded-standins/engine-build.txt) PASS, regenerated 731 bindings at ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](unloaded-standins/scene-test.txt) PASS, new `D3b unloaded-standins RESULT PASS` and prior D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](unloaded-standins/baseline-headless.txt) PASS |
| After full generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](unloaded-standins/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](unloaded-standins/exporter-build.txt) PASS; SDK selected with existing tools/dotnet_sdk.py |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](unloaded-standins/export-packed.txt) PASS; [exact command](unloaded-standins/export-command.txt), [output](unloaded-standins/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](unloaded-standins/packed-scene-test.txt) and [baseline](unloaded-standins/packed-baseline.txt) PASS |
| Explicit runtime assertions, fixture/source preservation, ancestry, evidence links and whitespace | [Verification](unloaded-standins/verification.txt) PASS |

The new test reopens a world with a disk-only mesh/Rigidbody under an external
folder. It shows the original cached stand-in, shifts origin and changes folder
position, scale and rotation, then saves without activating the cell. Geometry
changes, cell bytes and live folder state remain intact, no Rigidbody appears,
and visible stale geometry is retired. Hidden-ancestor Save As removes geometry;
reactivation reconstructs it. A real stand-in destination directory failure
reports failure without publishing the main file or source path/membership;
retry succeeds. Reopen/activation retains the external parent and matches the
projected geometry within 0.0001 metres (new fixture measured delta zero).
Prior held-folder coverage measures at most 1.9073486e-06 metres.

The earlier IO test now verifies that an unreadable obsolete source stand-in is
ignored and a mesh-free disk cell removes a stale destination cache. Its old
raw-cache-copy assertions intentionally no longer apply: cell data is authoritative.
No compiler/runtime fixes were needed after the initial implementation. Existing
warnings and expected refusal diagnostics remain. Combined real Rapier3D runtime
gates SKIP because its archive is absent. Native source unchanged, so sanitizer
tests were not repeated. No new loose export, interactive editor, NativeAOT,
replay/networking, authored/mixed-owner or non-Linux pass claimed. Full supported
build/execution matrix remains D13a.

## Exact remaining work

1. Finish complete world preparation without live moved-cell merges, including
   loaded/held/unloaded documents and stand-ins. Define cell reassignment after
   folder movement, immediate invalidation before save and deleted/reparented or
   missing external parents/references. Stage/publish the whole world with
   rollback and interruption-safe recovery for Save/Save As; test IO failures,
   process termination, source races and cleanup. Save-time unloaded stand-in
   regeneration is complete; do not repeat the held/floating-origin/folder work.
2. Finish minimum-revision activation, atomic project metadata publication,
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
   authored-feature host/standalone mixed-world conformance. D3c callbacks stay
   separate; prior checkpoints retain detailed ownership/replay requirements.

D3b stays unchecked with identical wording; no other item started. Full binding
generation precedes Player compilation on resume.

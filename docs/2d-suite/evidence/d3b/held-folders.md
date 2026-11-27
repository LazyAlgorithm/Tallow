# D3b checkpoint: held-cell folder projection

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `bf917d7b356a4cbfae09e64052d82595e6ae0b2e` from
[floating-origin persistence](floating-origin-save.md). Read Desktop roadmap,
source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and prior remaining
work. Reviewed baseline ancestry verified. Source worktrees remain intact.

## Change and boundaries

Held-cell stand-in baking projects the live scene's always-loaded folder tree
into the temporary nonplaying scene before loading the held render fragment.
The projection copies only IDs, parent links, local transforms and active state;
root positions add Origin once to match canonical held coordinates. No folder
components or other cells' meshes are copied. Held children therefore resolve
their saved external folder parents and follow current ancestor pose/visibility,
just as activation does. Held document bytes remain unchanged. Loaded stand-in
baking now checks each unit's ActiveInHierarchy, including its external ancestors.

No schema, revision, managed API, binding ABI, authored physics component, owner
policy, coordinator or D3c callback added. This fixes held projections through
nested always-loaded folders, not every external-parent operation. Moving folders
can move held objects across cell boundaries without updating saved membership;
unloaded-cell stand-ins copied from disk do not regenerate after ancestor edits.
Deleting/reparenting folders while cells are held/unloaded, missing parents and
general reference validation still need a defined persistence policy and tests.
Whole-world preparation, rollback and interruption-safe publication remain open.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial](held-folders/engine-build.txt), [diagnostic](held-folders/engine-build-diagnostic.txt) and [final](held-folders/engine-build-final.txt) full builds PASS; regenerated 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](held-folders/scene-test.txt) PASS, new `D3b held-folders RESULT PASS` and prior D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](held-folders/baseline-headless.txt) PASS |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final Player build](held-folders/player-build-final.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](held-folders/exporter-build.txt) PASS; SDK selected through existing tools/dotnet_sdk.py |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](held-folders/export-packed.txt) PASS; [exact command](held-folders/export-command.txt), [output](held-folders/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](held-folders/packed-scene-test.txt) and [baseline](held-folders/packed-baseline.txt) PASS |
| Explicit runtime assertions, source/fixture bytes, ancestry, links and whitespace | [Verification](held-folders/verification.txt) PASS |

Tests cover rotated/scaled nested folders, another loaded cell excluded from the
held bake, held text/external parent IDs/local poses, multiple origin shifts,
Save As/reopen at zero origin, folder translation/scale/rotation while held,
comparison with subsequent activation, and hidden/reactivated external ancestors.
The initial host run and diagnostic repeat failed one exact mesh-byte assertion:
held and activated matrix composition after ancestor edits differed by
`1.9073486e-06` metres. [Initial](held-folders/scene-test-initial.txt) and
[diagnostic](held-folders/scene-test-diagnostic.txt) logs retained. Tests now check
vertex positions within `0.0001` metres and compare the normalized mesh's topology,
colors and material settings exactly. Measured deltas are logged; original held
cell text still compares byte-for-byte. No compiler failures or corrective runtime changes after the initial implementation.

Existing warnings and expected refusal diagnostics remain. Actual combined
Rapier3D gates SKIP because its archive is absent. Native source unchanged, so
native sanitizer tests were not repeated. No new loose export, interactive editor,
NativeAOT, replay/networking, full authored/mixed-owner or non-Linux pass claimed.
Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Complete world save preparation without live moved-cell merges, including
   loaded/held/unloaded documents and stand-ins. Resolve cell reassignment and
   unloaded stand-in invalidation after folder movement, deleted/reparented or
   missing external parents, visibility and references. Stage/publish the whole
   world with rollback and interruption-safe recovery for Save/Save As. Test IO
   failures, process termination, source races and cleanup.
2. Finish minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered/idempotent migrations in
   [minimum-engine.md](minimum-engine.md). Revision 1 does not cover ownership;
   finish prerequisites before persisting authored owner semantics.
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
   separate. See prior checkpoints for detailed ownership/replay requirements.

D3b stays unchecked with identical wording; no other item started. Full binding
generation precedes Player compilation on resume.

# D3b checkpoint: minimum engine data revision gate

> Follow-up: [minimum activation](minimum-activation.md) (D3b1c) adds automatic
> activation on scene/prefab/streamed saves, atomic project metadata publication,
> selected-engine/player attestation and the shared ordered migration gate. This
> checkpoint's floor propagation, grammar and refusal behavior are unchanged.

Verified portion, 2026-11-27. **D3b remains open.** Resumes clean registered
`feature/2d-suite` at `de37fb0b4ac11b124162b1f70f2c0d0881e5578e`, the
[slider-axes checkpoint](slider-axes.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and
[atomic-save prerequisites](atomic-scene-save.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified; no setup needed.
Source/compiler/Rapier worktrees remain intact.

## Change and boundaries

Optional `minimumEngineDataVersion = 1` in `project.tallow` and exported
`game.tallow` declares a minimum **data compatibility revision**. This is a
monotonic integer independent of release names, exact engine pins and Git
ancestry; branch commits cannot be ordered as release versions. Missing means
legacy zero. Current revision 1 describes the scene/prefab `format 1 0` reader
and this gate; it does **not** advertise authored planar components or physics
ownership. A future incompatible semantic extension needs a new revision once
its implementation is complete. The existing exact-build lock remains separate.

`EngineDataVersion.bf`, the managed build tool and Python engine-version tools
use the same strict grammar: one unsigned decimal uint32, optionally surrounded
by whitespace. Duplicate declarations, missing equals/value, signs, fractions,
quoted values, suffixes, overflow and embedded NULs refuse. Comments beginning
with `#` and unrelated similarly prefixed keys are ignored. BOM/CRLF and leading
zeros work. Future valid revisions refuse with required/supported revision
numbers and a compatible-engine diagnostic.

Project load checks before relocation can save a new engine path. CLI and GUI
launcher entry points check before open/build/upgrade, and editor startup checks
even when entered directly. Native pin/upgrade and Python pin/check/verify/upgrade
entry points also check. Managed generation checks before creating its project
lock/generated files. Export checks before build/staging/output replacement.
Settings save preflights existing metadata, refuses future/malformed destinations
and never lowers an already published supported requirement. Save/reopen retains
revision 1, while a legacy settings save omits the optional field.

Export propagates the declared revision to the game's manifest, packed or loose.
GameMain validates the pack-aware manifest before creating GameApp, opening its
log/window, loading project settings, hosting managed gameplay or loading scenes.
No public managed API or binding ABI change.

This is an **opt-in metadata and executing-tool gate**, not the completed D2
persistence prerequisite. It does not automatically raise a project requirement
on a scene/prefab save, coordinate the project manifest and scene as a transaction,
attest the compatibility of a different selected engine root or stale precompiled
player, or retrofit refusal into old binaries that ignore unfamiliar keys.
Revision-qualified projects must be opened/built with the updated matching engine
and player; old readers remain unsupported for writes. Keep exact-build pins and
backups. Project settings retain their existing nontransactional file write;
no new project-save crash-atomicity guarantee is claimed. Streamed-world multi-file
transactions, minimum revision activation with new semantics and migrations remain
unfinished. No owner field, ECS body authoring or shared pose coordinator added.

## Verification

Linux x64 Debug/JIT only. Commands from suite root; SDK selected with the existing
`tools/dotnet_sdk.py`. Raw-log trailing whitespace normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline ancestry | Clean intended checkpoint, registered branch and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial](minimum-engine/engine-build.txt), [corrected](minimum-engine/engine-build-corrected.txt) and [final](minimum-engine/engine-build-verified.txt) builds PASS; 731 regenerated bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff |
| Same command while adding tests | [One failed build](minimum-engine/engine-build-final.txt): test cleanup used unsupported Directory.Delete overload; corrected to delete test file then folder |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](minimum-engine/scene-test-final.txt) PASS; new minimum-engine parser and actual project save/reopen gates plus every previous D3b/D3a gate |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](minimum-engine/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once and Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](minimum-engine/player-build.txt) PASS |
| Engine-SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Corrected exporter build](minimum-engine/exporter-build-corrected.txt) PASS; [initial failure](minimum-engine/exporter-build.txt) appended metadata before declaring StringBuilder, corrected to append immediately after declaration |
| `python3 tools/test_engine_data_version.py --player "$PWD/Player/build/Debug_Linux64/TallowPlayer/TallowPlayer"` | [Final command tests](minimum-engine/command-tests-packed.txt) PASS; 16 invalid/future cases through real launcher run/build/upgrade, managed generation/export, Python pin/verify/upgrade and loose player refusal; all files **and directories** unchanged. Valid declarations also generate managed projects. Checksummed packed future/duplicate manifests refuse before game startup |
| Engine-SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export <copied-baseline-project> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](minimum-engine/export-packed.txt) PASS; tracked baseline copied to isolated project with revision 1 added; [exact location](minimum-engine/export-output.txt) |
| Same export to fresh `<fresh-temp>/loose` with `--loose` | [Loose export](minimum-engine/export-loose.txt) PASS; game.tallow retains revision 1 |
| In each export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](minimum-engine/packed-scene-test.txt), [packed baseline](minimum-engine/packed-baseline.txt), [loose gates](minimum-engine/loose-scene-test.txt), [loose baseline](minimum-engine/loose-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions; pack manifest inspection; source/whitespace/link review; baseline fixture bytes and dev fingerprint | [Verification](minimum-engine/verification.txt) PASS |

Real settings tests retain the requirement across save/reopen and refuse a
future/malformed destination without changing bytes, even after a prior successful
load. Future load refuses before a missing engine path can trigger relocation.
Expected refusal/format/save/Missing2D diagnostics remain. Real combined Rapier3D
runtime gates explicitly SKIP because its archive is absent. Existing warnings
remain. The two compile errors above were test/insertion mistakes, each resolved
by one targeted correction; no runtime test failures.

## Exact remaining work

1. Complete [atomic-scene-save.md](atomic-scene-save.md)'s streamed-world save
   transactions: loaded/held/unloaded cells, Save As/stand-ins, failure propagation,
   rollback and interrupted saves. Finish minimum-revision activation before
   persisting owner semantics: atomic project metadata publication with new scene/
   prefab semantics, selected-engine/player compatibility verification and refusal,
   ordered/idempotent shared migrations and owner field round trips. Do not reuse
   revision 1 to imply that unfinished ownership is implemented. Older binaries
   cannot be retroactively made safe editors.
2. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state, registration/queries,
   activation/removal/teardown, validation, mappings, filters/layers and persisted
   authoring configuration beside 3D components on the same GameObject. Connect
   existing joint motors/limits/axes; degree conversion and break forces pending.
3. Install Scene capture/prepare/solve/readback/final follower refresh and single
   PhysicsPoseCommit, owner policy/default/validation and effective followers.
   Preserve authority on failures, acknowledge Transform versions, queue late and
   ancestor edits, reset interpolation/rollback after ownership/motion changes.
   Scene still solves worlds separately; TransformData has no owner policy.
4. Resolve listener validation/material policy, boundary-persistent recontact
   provenance, Rapier3D support or explicit mixed-owner rejection, provider-failure
   recovery and old/new follower endpoint waking/cache invalidation. Refresh final
   contacts/queries without another dynamics solve.
5. Actual same-GameObject dual-body tests for both owners: velocity-retaining
   teleports, parenting/reparenting, moving/singular/sheared ancestors, residual
   tilt/off-plane preservation, transitions and joints involving followers.
6. Map dimension-local contacts/queries to authored GameObjects; common-pattern
   C# APIs, debug draw/diagnostics, bindings, all authored-feature host conformance,
   component/prefab/project persistence and standalone mixed-world delivery.
   D3c gameplay callbacks stay separate.

No full authored/mixed-owner conformance, owner/body/joint persistence, interactive
editor, NativeAOT, replay/networking, combined real Rapier3D or non-Linux pass is
claimed. Packed/loose evidence here concerns the existing baseline and internal
facade, not a complete authored 2D game. Full supported build/execution matrix
remains D13a. D3b stays unchecked; no other item started.

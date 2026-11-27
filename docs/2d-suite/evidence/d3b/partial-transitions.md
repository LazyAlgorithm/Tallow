# D3b checkpoint: partial-cell background and unload transitions

Verified portion, 2026-11-27. **D3b remains open.** Resumed registered clean
`feature/2d-suite` at `7b14f73f079e0d5a1d2df34ea0093c0654111905` from
[offline cell merges](offline-merges.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract. Worktree registration,
branch and reviewed-baseline ancestry verified; no setup or source-tree edits.

## Change

A partially populated cell retains offline residents while its live newcomers
remain in the scene. A background request captures that offline fragment.
Unloading the live portion updates the retained fragment with those newcomers.
Previously the pending request could then activate its older copy and consume the
new retained text, losing the newcomers and their latest pose.

`WorldStreamer.Unload` now cancels the pending request after preparing retained
text and before destroying live objects. The next request reads the combined
fragment. This also prevents a request from undoing an explicit eviction. Ordinary
fully loaded runtime eviction still discards unsaved edits and reloads saved data.
Partial runtime eviction temporarily retains both fragments, including the latest
live pose, until activation; no disk publication is implied by eviction.

The regression deterministically constructs a real `CellLoad` from retained text,
representing a request already ready for background completion. Both editor
(`hold=true`) and runtime (`hold=false`) unload reproduced the loss. After the fix,
normal `Update` completes a fresh request and loads both objects exactly once,
with original IDs and the latest pose. Tests also cover repeated Update, ordinary
fully loaded runtime eviction, successful save cancellation of an older pending
request, and background activation beside an already-live third object. Resident
Rigidbody components remain absent until activation, then appear exactly once.
These are component lifecycle tests; no authored 2D body/pose-owner conformance is
claimed. Disk-thread scheduling and large-asset loading latency are not exercised
by the new deterministic fixture.

## Verification

Linux x64 Debug/JIT packed only; commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](partial-transitions/build-regression.txt) PASS; new tests compiled without corrections |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](partial-transitions/scene-regression.txt) FAIL in both unload modes, proving stale-request loss |
| Same full build after fix | [Engine build](partial-transitions/engine-build.txt) PASS; 731 bindings regenerated at ABI `7d53a43cda9c2060`, no generated API diff |
| Same launcher test after fix | [Host gates](partial-transitions/scene-test.txt) PASS, including `D3b partial-transitions RESULT PASS` and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](partial-transitions/baseline-headless.txt) PASS |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](partial-transitions/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](partial-transitions/exporter-build.txt) PASS; selected by existing `tools/dotnet_sdk.py` |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](partial-transitions/export-packed.txt) PASS; [exact command](partial-transitions/export-command.txt), [output path](partial-transitions/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](partial-transitions/packed-scene-test.txt) and [baseline](partial-transitions/packed-baseline.txt) PASS |
| Explicit runtime gate/baseline assertions, source/fixture preservation, ancestry, links and whitespace | [Verification](partial-transitions/verification.txt) PASS |

One targeted source correction fixed the reproduced bug; no compiler fixes.
Existing warnings and expected refusal diagnostics remain. Actual combined
Rapier3D engine gates SKIP because its archive is not linked. Native sources
unchanged, so sanitizer suites not repeated. No interactive editor, new loose
export, NativeAOT, replay/networking, combined Rapier3D or non-Linux pass claimed.
Full supported build/execution matrix remains D13a.

## Exact remaining work

1. Whole-world immutable preparation, stand-in staging, atomic publication,
   rollback/crash recovery, cleanup and source-race protection. Current rollback
   only restores replaced in-place merge sources. Test failed restoration,
   emptied-cell deletion, process termination and recovery. Background completion
   of retained partial fragments, pending-request cancellation on unload/save and
   runtime partial/full eviction are now covered; do not repeat those checks.
   Disk-thread timing, asset-dependent completion, source changes during IO and
   background range withdrawal still need coverage.
2. Offline cell reassignment after folder movement and immediate preview
   invalidation before save, including changes to partial live/offline composition.
   Global cross-cell validation and automatic orphan repair remain unimplemented;
   missing/deleted-parent refusal and persistent-folder reparenting are covered.
3. Minimum-revision activation, atomic project metadata publication,
   selected-engine/player compatibility and ordered/idempotent migrations in
   [minimum-engine.md](minimum-engine.md), before authored owner persistence.
4. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state, common registry/query
   integration, lifecycle, validation, persistence beside 3D components and managed
   component/query APIs. Persist shared owner policy and install the Scene
   capture/prepare/solve/readback/follower-refresh/single-commit coordinator.
   TransformData still lacks the policy; Scene still solves worlds separately.
5. Listener/material/recontact policy, follower waking/cache refresh and provider
   recovery, plus Rapier3D support or explicit mixed-owner rejection. Complete
   same-GameObject teleport/parent/off-plane/owner-transition/follower-joint tests,
   dimension-local contacts/queries, debug draw/errors, scene/prefab/project
   persistence, bindings and authored-feature host/standalone conformance.
   D3c callbacks remain separate. Prior checkpoints retain detailed requirements.

D3b stays unchecked with identical checklist wording. No other item started.
Full binding generation precedes Player compilation on resume.

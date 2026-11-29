# D3b checkpoint: cancel withdrawn background cell loads

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `6cc7fb4e98b2e5a12cd5a96e69271af5a0aa93f9` from
[partial transitions](partial-transitions.md). Read Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract. Worktree, branch and
reviewed-baseline ancestry verified. No setup or source-worktree edits.

## Change

A pending cell request could complete after its streaming source moved away,
became inactive or reduced its radius. Ready requests could instantiate offline
Rigidbody components outside the requested area, and requests remained pending
when there were no sources or active cameras.

`WorldStreamer.Update` now cancels pending loads outside every current source's
load radius before scheduling or completing requests. With no sources it clears
pending loads. Cancellation retains held edits and saved files. Loaded-cell
unload hysteresis still applies to already active cells; pending cells must be
within the load radius. Sources include the existing active-camera fallback and
per-source extra radius. Requests still wanted by another source remain eligible.
Cancellation uses the existing CellLoad destructor, which joins disk reads; this
is lifecycle correctness, not a claim of nonblocking IO cancellation.

Regression fixtures cover held text and real disk-thread reads under source
movement, deactivation, load-radius reduction and extra-radius withdrawal. They
assert no offline Rigidbody activation, unchanged activation/eviction counters,
exact held-text and disk-byte retention, then re-request through a second source
with extra radius, preserving identity, pose and exactly one component. Repeated
Update does not duplicate activation. The pre-fix run failed the new assertions;
one targeted source correction passed them. No compiler corrections required.
These tests exercise streaming/component lifetime, not authored 2D body or shared
pose ownership conformance. Asset-dependent delays and disk edits during IO are
not covered.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](range-withdrawal/build-regression.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](range-withdrawal/scene-regression.txt) FAIL, new withdrawal assertions reproduced |
| Same full build after fix | [Engine build](range-withdrawal/engine-build.txt) PASS; 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060` and generated API |
| Same launcher test after fix | [Host gates](range-withdrawal/scene-test.txt) PASS, including `D3b range-withdrawal RESULT PASS` and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](range-withdrawal/baseline-headless.txt) PASS |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](range-withdrawal/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](range-withdrawal/exporter-build.txt) PASS; SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | PASS: [Packed export](range-withdrawal/export-packed.txt); [exact command](range-withdrawal/export-command.txt), [output](range-withdrawal/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | PASS: [Packed gates](range-withdrawal/packed-scene-test.txt), [baseline](range-withdrawal/packed-baseline.txt) |
| Explicit gates, fixture/source preservation, ancestry, links and whitespace | PASS: [Verification](range-withdrawal/verification.txt) |

Existing warnings and expected refusal diagnostics remain. Actual combined
Rapier3D gates SKIP because the archive is not linked. Native code unchanged;
sanitizer tests not repeated. No interactive editor, new loose export, NativeAOT,
replay/networking, actual combined Rapier3D or non-Linux pass claimed. Full
supported build/execution matrix stays D13a.

## Exact remaining work

1. Whole-world immutable document/stand-in preparation, staging, atomic
   publication, complete rollback/crash recovery/cleanup and source-race
   protection. Include failed restoration, failure after emptied-cell deletion,
   process termination and recovery. Asset-dependent completion and edits to
   source files during IO remain unverified. Background range withdrawal is now
   covered, alongside prior partial-fragment activation, unload/save cancellation
   and runtime eviction; do not repeat these completed tests.
2. Offline reassignment after folder movement and immediate preview invalidation,
   including partial live/offline composition. Global cross-cell validation and
   automatic orphan repair remain absent; missing/deleted-parent refusal and
   persistent-folder reparenting are already covered.
3. Minimum-revision activation, transactional project metadata, selected-engine/
   player compatibility and ordered/idempotent migrations before owner fields;
   see [minimum engine](minimum-engine.md).
4. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state and common registration,
   query, lifecycle, validation and persistence beside 3D. Managed component/query
   APIs; persisted shared owner policy; Scene capture/prepare/solve/readback/
   follower-refresh/single-commit coordinator. TransformData still lacks owner
   policy; Scene still solves worlds separately.
5. Listener/material/recontact policy, follower waking/cache refresh and provider
   recovery, Rapier3D support or explicit mixed-owner rejection. Complete
   same-GameObject teleport/parent/off-plane/owner-transition/follower-joint tests,
   dimension-local contacts/queries, debug draw/errors, bindings, scene/prefab/
   project persistence and authored-feature host/standalone conformance. D3c
   callbacks remain separate; prior checkpoints retain detailed requirements.

D3b stays unchecked, checklist wording unchanged. No other item started.
Full binding generation precedes Player compilation on resume.

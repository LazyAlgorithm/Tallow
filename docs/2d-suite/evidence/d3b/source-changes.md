# D3b checkpoint: refuse changed background cell sources

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `ed42dab5083fdbef23334815ab065770f2e7b688`, following
[range withdrawal](range-withdrawal.md). Read the Desktop roadmap, source
AGENTS.md, suite ARCHITECTURE.md and accepted D2 contract; verified worktree,
branch and reviewed-baseline ancestry. No setup or source-worktree changes.

## Change

A background CellLoad could finish reading, wait for asset adoption, then activate
obsolete body/component configuration after its authoritative source changed.
If newer held text replaced its source, completion also consumed those edits.

Ready requests now compare the captured text against the current authoritative
source immediately before creating any entities. Held requests require matching
current held text. Disk requests require no held replacement and matching bytes
from the same pack-aware path. Edited, deleted or unreadable documents and held/
disk authority changes discard the request with a path-specific warning. Current
held text and files remain untouched, and a fresh request scans the latest source
and its dependencies. Activation still uses the existing complete-cell preflight.

Comparison is by bytes, independent of size/timestamp. Disk-backed completion
performs one synchronous document reread on the main thread; this correctness
tradeoff is not a frame-time improvement. There is no external-writer lock or
transaction: a writer can still change a file after the comparison or during a
read. Whole-world save races, rollback and crash recovery remain pending.

## Regression coverage

Real disk-thread reads and held snapshots capture an original Rigidbody object.
An unadopted AssetLoader.Job in the ordinary Batch readiness gate deterministically
delays activation; this is a dependency-readiness seam, not real decoding/GPU
adoption coverage. Six cases change the source during that interval:

- Equal-length disk pose edit, deleted source, and incompatible schema replacement.
- New held text replacing held text, held text superseding a disk request, and
  held text removed in favor of disk data.

Before the fix all six activated stale data; two also discarded newer held text.
After the fix none creates an entity/Rigidbody component, consumes current held edits, changes
NextId, activation/eviction counters or loaded membership, or overwrites disk data.
After restoring a readable source when necessary, normal background retry keeps
the original identity and edited pose and adds exactly one Rigidbody component. Repeated Update
is idempotent. These cover component persistence/lifetime prerequisites; authored
2D bodies, pose ownership and full feature conformance remain unfinished.

## Verification

Linux x64 Debug/JIT only. Commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean intended checkpoint, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` before fix | [Regression build](source-changes/build-regression.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` before fix | [Regression](source-changes/scene-regression.txt) FAIL, six stale-activation cases reproduced |
| Same full build after fix | [Engine build](source-changes/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, unchanged generated API |
| Same launcher test after fix | [Host gates](source-changes/scene-test.txt) PASS, including `D3b source-changes RESULT PASS` and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](source-changes/baseline-headless.txt) PASS |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](source-changes/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](source-changes/exporter-build.txt) PASS; SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](source-changes/export-packed.txt) PASS; [exact command](source-changes/export-command.txt), [output](source-changes/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](source-changes/packed-scene-test.txt) and [baseline](source-changes/packed-baseline.txt) PASS |
| Explicit gates, baseline/source preservation, ancestry, evidence links and whitespace | [Verification](source-changes/verification.txt) PASS |

Existing compiler warnings and expected refusal diagnostics remain. Actual
combined Rapier3D gates SKIP because the archive is not linked. Native code
unchanged; sanitizer suites not repeated. The standalone player contains packed
baseline assets; new mutation tests use isolated temporary loose cell documents.
No actual decoding/adoption delay, interactive editor, new loose export,
NativeAOT, replay/networking, combined Rapier3D or non-Linux pass claimed. Full
supported build/execution matrix remains D13a.

## Exact remaining work

1. Immutable whole-world document/stand-in preparation, staging/publication,
   complete rollback and crash recovery/cleanup. Cover emptied-cell deletion,
   failed restoration, termination and source-writer races; the new preactivation
   comparison does not close the external-writer window. Exercise actual
   asset-dependent completion rather than only the readiness seam. Do not repeat
   completed stale-source rejection/retry, range withdrawal, partial transitions,
   no-activation merges, hierarchy, save-time stand-ins or origin tests.
2. Offline reassignment after folder movement and immediate preview invalidation,
   including partial live/offline composition. Global cross-cell validation and
   automatic orphan repair remain absent; missing-parent refusal and persistent
   folder reparenting are covered.
3. Minimum-revision activation, transactional project metadata, selected-engine/
   player compatibility and ordered/idempotent migrations before owner fields;
   see [minimum engine](minimum-engine.md).
4. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data/state, shared registration,
   query/lifecycle/validation and scene/prefab/project persistence beside 3D;
   managed component/query APIs and persisted shared owner policy. Implement the
   Scene capture/prepare/solve/readback/follower-refresh/single-commit coordinator.
   TransformData still lacks owner policy; Scene still solves worlds separately.
5. Listener/material/recontact policy, follower waking/cache refresh and provider
   recovery; Rapier3D support or explicit mixed-owner rejection. Complete authored
   feature host/standalone conformance, same-GameObject teleport/parent/off-plane/
   owner-transition/follower-joint tests, dimension-local contacts/queries, debug
   draw/errors and regenerated bindings. D3c callbacks remain separate.

D3b stays unchecked with identical checklist wording. No other item started.
Finish full binding generation before Player compilation on resume.

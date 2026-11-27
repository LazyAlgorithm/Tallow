# D3b checkpoint: all-hit planar ray queries

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `3aa5396edf73743b99c37f30cf8931c1bbcd542f`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted
[D2 contract](../../architecture.md), [fixed frames](fixed-frames.md) and
[persistence prerequisites](source-changes.md). Reviewed-baseline ancestry
verified; source/compiler/provider worktrees remain intact.

## Change and limits

The planar provider previously exposed only the closest ray intersection.
`PhysicsWorld2D.RaycastAll`, its Rapier implementation and additive C entrypoint
`tn_physics2d_ray_all` now expose every intersected collider, ordered by increasing
distance then body ID for exact ties. A short buffer receives the nearest prefix;
return value is always the total count. Empty buffers count hits. Interior origins
use solid distance-zero semantics. Queries select membership independently of
physical pair masks and support sensor inclusion and world-local body exclusion.
Zero mask is valid. Invalid inputs/provider failures return -1 before any buffer
writes, including nonfinite inputs, nonunit directions, nonpositive ranges,
overflowing endpoints, malformed native booleans, negative capacity, null nonempty
buffers and stale/foreign exclusions. The unavailable-provider stub fails safely.

Reuses existing query refresh, filters and hit layout. Observes insertion, live
pose/filter/sensor changes and removal without integration, waking sleepers or
consuming/replacing ordered pair events. Current implementation traverses the
provider twice and allocates/sorts complete temporary results, even for count-only
queries. This is not an allocation-free managed NonAlloc surface. One collider
per body remains; compound geometry/per-collider materials and identity remain
pending. No upstream provider patch, public managed API/ABI change, authored ECS
schema, persistence migration, pose coordinator or D3c dispatch added.

## Verification

Linux x64 Debug/JIT only. Logs: [ray-all/](ray-all/).

- Native: mixed box/circle/capsule, static/kinematic/dynamic, solid/sensor fixtures
  inserted in reverse spatial order, tied hits, nearest prefix/count/full buffer,
  world point/normal/distance, nearest-ray agreement, high/zero layer bits,
  physical mask independence, exclusion, world isolation, endpoint/interior
  origin, short miss, live pose/filter/sensor changes, removal and empty teardown.
- Native validation checks every float field with NaN and both infinities,
  malformed direction/range/boolean/capacity/buffer/handle and endpoint overflow.
  Rejected calls leave sentinel bytes intact. Repeated successful queries preserve
  sleeping body pose/velocity and exact ordered pair-event bytes; query after
  removal does not consume the pending removed stop event.
- Host and packed player exercise the Beef ABI, sorted full/count/truncated
  results, geometry/filters/sensors/world isolation, live changes, input errors,
  sleep/event preservation and teardown. Prior corresponding D3b/D3a gates pass.
  D1 baseline retains y=0.4800, Ground contact, trigger Enter/Exit, ray, hierarchy,
  one Start and Destroy.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean checkpoint, registration/ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native suite](ray-all/native.txt) PASS, GCC C++20 Werror |
| Same command `--sanitize` | [ASan/UBSan/leaks](ray-all/native-sanitize.txt) PASS, Clang; Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](ray-all/engine-build.txt) PASS, 731 bindings regenerated; unchanged ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](ray-all/scene-test.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](ray-all/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](ray-all/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](ray-all/exporter-build.txt) PASS; SDK selected via tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](ray-all/export-packed.txt) PASS, [exact command](ray-all/export-command.txt), [output](ray-all/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](ray-all/packed-scene-test.txt), [baseline](ray-all/packed-baseline.txt) PASS |
| C11 header include, Python syntax, gates/baseline/source/ancestry/roadmap/link/whitespace checks | [Verification](ray-all/verification.txt) PASS |

Initial engine compile caught a test-only SizedArray pointer accessor; replaced
with an address-of-element span and reran ([initial log](ray-all/engine-build-initial.txt)).
Existing compiler warnings/refusal diagnostics remain. Actual combined Rapier3D
gates SKIP (archive not linked). Interactive editor, new loose export, NativeAOT,
replay/networking, authored planar persistence and non-Linux execution remain
unverified. Full supported matrix stays at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, rollback/crash recovery/cleanup, emptied-cell
   deletion/restoration/termination/external-writer races, real asset completion,
   immediate preview invalidation/offline reassignment/global orphan handling,
   revision activation/transactional metadata/selected-engine gates/idempotent
   migrations. Do not repeat verified streaming fixes.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers/body mapping, material assets/joints
   and full scene/prefab/project persistence. Wire live controls, point actions
   and full collider geometry preparation/local angle into synchronization with
   disable/diagnostic/recovery. Compound mass/per-collider materials remain.
   Authored fixed joints can use independent local poses with degree conversion.
3. Persist shared Transform ownership; install guarded Scene capture/prepare/
   solve/readback/follower-refresh/single-commit coordination, parent validation,
   freeze/recovery/late edits and follower listener/material/recontact/waking/
   recovery/action authority. Rapier3D support or explicit mixed-owner rejection
   remains. TransformData lacks owner policy; Scene still solves worlds separately.
4. Managed component/query APIs (including all-hit planar rays)/degree conversion,
   regenerated bindings, complete authored-feature and same-GameObject both-body
   teleport/parent/off-plane/owner-transition/follower-joint host/player conformance,
   dimension-local contacts/queries, debug draw, teardown/errors and provider CCD
   limits. D3c callbacks remain separate.

Do not repeat verified ray-all/fixed-frame/reflected-frame/geometry/pose adapters,
live controls, point actions or streaming fixes. Full binding generation precedes
Player compilation. Checklist unchanged and unchecked; no other item started.

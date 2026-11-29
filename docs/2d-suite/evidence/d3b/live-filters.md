# D3b checkpoint: live planar collision filters

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `76fe310cd4188170edf55d6564b1b0e3d77e7cbd` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract
and [source-change checkpoint](source-changes.md). Reviewed-baseline ancestry
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` passed. No setup needed.

## Change

Previously planar membership/masks could only be configured at creation.
`PhysicsWorld2D.SetCollisionFilter` now replaces them on the existing collider
through one provider operation. Body/collider identities, geometry, mass,
velocity, forces, motion, targets and joints are retained. No extra integration
or Transform writes occur. All 32 membership/mask bits are usable, including
zero. Each physical pair must satisfy both endpoints' filters. Query masks
select membership independently of physical masks, so noncolliding colliders
remain queryable.

Queries see membership edits immediately through ordinary query refresh.
Edits preserve the current event buffer. The next solve replaces it with that
tick's transitions; post-solve contact refresh appends changes, allowing
Enter/Exit/Enter in one tick. Repeated refresh is idempotent. Unchanged filters
preserve sleep, allowing eventual component synchronization without waking
every body. The pinned provider wakes former sleeping contact peers on the
next solve when a support's filter excludes them. The setter itself does not
promise immediate waking or immediate endpoint-contact publication.

Calls require the main thread between solves. Invalid, stale and foreign-world
IDs return false without changes. The no-provider bridge exports the symbol
and fails safely. This is an internal provider primitive; project layer-table
mapping, authored component synchronization and public C# APIs remain pending.
The original idea of replacing every body setting was narrowed after inspecting
the pin: it has no general atomic body-settings replacement or live can-sleep
setter. Live material/dynamics controls are not supplied by this checkpoint.

## Verification

Linux x64 Debug/JIT packed only; commands from suite root unless stated.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended branch/worktree/ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native suite](live-filters/native-test.txt) PASS, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [Clang ASan/UBSan/leak suite](live-filters/native-sanitize.txt) PASS; Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial build](live-filters/engine-build.txt) caught int/int32 test assignment; one targeted fix; [final full build](live-filters/engine-build-final.txt) PASS, 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](live-filters/scene-test.txt) PASS: new live-filters and all prior corresponding D3b/D3a gates |
| Same launcher/project, `--headless --frames 9000` | [D1 baseline](live-filters/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](live-filters/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](live-filters/exporter-build.txt) PASS; existing tools/dotnet_sdk.py selects SDK |
| Engine-SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-filters/export-packed.txt) PASS; [exact command](live-filters/export-command.txt), [destination](live-filters/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-filters/packed-scene-test.txt) and [baseline](live-filters/packed-baseline.txt) PASS |
| Explicit runtime assertions, C11 header syntax, fixture bytes, source fingerprint, ancestry, evidence links and whitespace | [Verification](live-filters/verification.txt) PASS |

New native tests cover solid/trigger physical-filter transitions at both
endpoints, high/zero bits, query membership before integration, ray/overlap
queries with zero physical masks, nonconsuming ordered events, same-tick
recontact, no integration on refresh, original joint handles/exclusion, unchanged
pose/velocity/pending force, no-op sleep and actual sleeping-support removal.
They also cover independent worlds, null/zero/foreign/stale IDs, removal and
replacement IDs, edits before first solve and query-refresh retention of pending
changes. Beef tests exercise the real new CLink signature and high-bit uint32
ABI, solid/sensor transitions, live ray visibility, recontact, repeated refresh,
pending changes, sleep, isolation and teardown. Existing native and host gates
reran. No runtime or native fixes were needed.

Both D1 runs retain y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy,
Start once and Destroy. Existing warnings and expected refusal diagnostics
remain. Actual combined Rapier3D gates SKIP because its archive is not linked.
No authored/mixed-owner conformance, interactive editor, new loose export,
NativeAOT, replay/networking or non-Linux pass is claimed. Full supported build
and execution matrix remains D13a. Source/compiler/Rapier worktrees intact;
only the launcher's generated fixture engine-path line was removed after runs.

## Exact remaining work

1. Continue [source-changes.md](source-changes.md)'s persistence prerequisites:
   immutable whole-world staging/publication, rollback/crash recovery/cleanup,
   emptied-cell deletion/failed restoration/termination and external-writer
   races; actual asset-dependent completion; immediate preview invalidation,
   offline reassignment/global validation/orphan handling; minimum-revision
   activation, transactional metadata, selected-engine/player attestation and
   ordered migrations before owner fields. Do not repeat prior verified
   streaming fixes or this live-filter provider work.
2. Dedicated ECS Rigidbody2D/Collider2D/Joint2D configuration/runtime state on
   ordinary GameObjects beside 3D components: registration/query/lifecycle,
   validation/body mapping, layer-table mapping, filter synchronization and
   full scene/prefab/project persistence. Add managed component/query/action
   APIs with public degree conversion; regenerate bindings.
3. Persist shared Transform ownership, then implement Scene capture/prepare/
   solve/readback/follower-refresh/single-commit orchestration. Scene still
   solves worlds separately; TransformData has no owner policy. Resolve
   listener/material/recontact/waking/recovery semantics and Rapier3D support
   or explicit mixed-owner rejection. Live material/body-setting replacement
   and authored joint controls remain to integrate or implement.
4. Complete authored-feature host/standalone conformance for all D3b features,
   same-GameObject teleports/parenting/off-plane pose, owner transitions and
   follower joints; final dimension-local contacts/queries, debug draw and
   diagnostics. Provider tests do not substitute for these gates. Keep D3c
   callback dispatch separate. Finish full generation before Player builds.

D3b stays unchecked with identical checklist wording; no other item started.

# D3b checkpoint: live planar gravity scale

Verified portion, 2026-11-27. **D3b remains open.** Resumed the clean registered
`feature/2d-suite` worktree at `5a0754be71fafe4cae75e137033b8607d61f2e0f`
after reading the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md,
accepted D2 contract and [last checkpoint](live-materials.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetGravityScale` and its Beef/native adapter edit one body's
gravity multiplier through the pinned provider's existing setter. Finite signed
values match creation: zero disables gravity and negative values reverse it.
A changed value wakes a dynamic body immediately; equal assignments preserve
sleep (including +0/-0). Static and position-based kinematic bodies store the
setting for later dynamic transitions. Calls run on the main thread between
solves, return false for invalid values/handles/provider failure, and do not
solve or publish contacts. No provider patch/rebuild was needed.

Body/collider/joint identity, pose, velocity, pending force/kinematic target,
CCD status, query identity and ordered events survive the edit. Changing the
world gravity remains independent. Forces still last one step, and real motion
type transitions retain their existing motion reset behavior. This is an
internal provider contract; authored body synchronization, managed APIs and
the D2 pose coordinator are still pending. No serialization field, schema,
minimum revision or D3c callback dispatch was added.

## Verification

Linux x64 Debug/JIT packed only. Commands run from the suite root unless stated.
Raw logs live in [live-gravity-scale/](live-gravity-scale/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended branch, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](live-gravity-scale/native-test.txt) PASS, GCC C++20 warnings-as-errors, all fixtures including new gravity scale and unavailable-provider stub |
| Same with `--sanitize` | [ASan/UBSan/leaks](live-gravity-scale/native-sanitize.txt) PASS; Clang bridge/fixtures instrumented, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full engine build](live-gravity-scale/engine-build.txt) PASS on first attempt; native/Beef/managed/language service, regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](live-gravity-scale/scene-test.txt) PASS new gravity-scale and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](live-gravity-scale/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](live-gravity-scale/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](live-gravity-scale/exporter-build.txt) PASS; SDK selected through tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](live-gravity-scale/export-packed.txt) PASS; [exact command](live-gravity-scale/export-command.txt), [destination](live-gravity-scale/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](live-gravity-scale/packed-scene-test.txt) and [baseline](live-gravity-scale/packed-baseline.txt) PASS |
| Explicit corresponding gates, fixture bytes, source fingerprint, ancestry, append-only roadmap/checklist, links and whitespace | [Verification](live-gravity-scale/verification.txt) PASS |

Native checks cover zero/positive/negative/fractional gravity, independent world
gravity, signed vector acceleration, preserved linear/angular motion and pending
force, retained joint and query identity, pending kinematic target, stored setting
through static/kinematic-to-dynamic transitions (including sensors), sleep/wake,
invalid NaN/Inf/null/zero/stale/foreign handles, event retention, repeated contact
refresh and teardown. Beef tests verify actual native signatures, acceleration,
pose/velocity retention, world isolation, sleep/no-op and wake, validation,
kinematic targets, motion transitions and stale-handle rejection.

Host/packed D1 runs retain y=0.4800, Ground contact, trigger Enter/Exit, ray and
hierarchy checks, Start once and Destroy. Existing warnings and expected refusal
diagnostics remain. Actual combined Rapier3D runtime gates SKIP because its
archive is not linked. Authored-feature and shared-body pose conformance,
interactive editor, new loose export, NativeAOT, replay/networking and non-Linux
execution remain unverified. Full supported build/execution matrix stays D13a.
Project round-trip tests in the existing host suite pass, but no authored planar
component persistence is claimed.

## Exact remaining work

1. Persistence prerequisites in [source changes](source-changes.md): immutable
   whole-world documents/stand-ins, staging/publication, full rollback/crash
   recovery/cleanup, emptied-cell deletion, failed restoration, termination and
   external-writer races; real asset decode/adoption completion; immediate
   preview invalidation, offline reassignment and global cross-cell/orphan
   handling; minimum-revision activation, transactional metadata,
   selected-engine/player compatibility and ordered migrations.
2. Dedicated Rigidbody2D/Collider2D/Joint2D ECS configuration/runtime data on
   ordinary GameObjects beside 3D components; shared registration, queries,
   lifecycle, validation, layer/body mapping, material assets, authored joints
   and complete scene/prefab/project persistence. Wire live filters/materials/
   gravity scale into synchronization. Other live dynamics controls (mass,
   damping, sleep policy, CCD, rotation locks) and material combine rules remain
   pending. Add managed component/action/query APIs and degree conversion;
   regenerate bindings.
3. Persist shared Transform ownership and implement Scene capture/prepare/solve/
   readback/follower-refresh/single-commit orchestration. TransformData still
   lacks owner policy; Scene still solves worlds separately. Resolve follower
   listener/material/recontact/waking/recovery policy, plus Rapier3D support or
   explicit mixed-owner rejection. This setter does not supply authority checks.
4. Full authored-feature host/standalone conformance for every D3b feature,
   same-GameObject teleports/parenting/off-plane pose, owner transitions,
   follower joints, dimension-local contacts/queries, debug draw and error
   reporting. Provider tests do not substitute for these gates. Keep D3c
   gameplay dispatch separate.

Do not repeat completed live gravity/material/filter work or prior verified
streaming fixes. Full binding generation precedes Player compilation. D3b stays
unchecked with identical checklist wording; no other item started.

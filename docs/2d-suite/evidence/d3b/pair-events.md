# D3b follow-up: preserve solver and follower-refresh pair events

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`ed124f2562255b501c59448bc8d27abe1a130ab4`. Read the Desktop roadmap,
`tallow-dev/AGENTS.md`, suite `ARCHITECTURE.md`, accepted D2 contract and D3b
checkpoint. `git status --short --branch`, `git rev-parse HEAD`,
`git worktree list --porcelain` and reviewed-baseline ancestry all passed.

**D3b remains incomplete.** This is a verified contact-provider checkpoint,
not ECS body authoring, shared pose ownership, C# callback dispatch or component
persistence. No other item was started. The local commit ID is recorded in the
Desktop roadmap after committing this evidence.

## Implementation

The production bridge previously called `r2Step` and `r2DetectCollisions` with
no event collector. Endpoint overlap snapshots alone lose a CCD sensor that
starts and stops in one solve, or a solve contact removed by follower refresh.
Each world now owns and frees a native event collector. Both body creation
paths enable collision events. After each successful solve/refresh, copy the
start/stop transitions into engine-owned `TnPairEvent2D` data and clear the
native collector. `PhysicsWorld2D.PairEvents` exposes that fixed-layout data to
Beef with body IDs and started/sensor/removed flags.

A successful step replaces the tick buffer; contact refresh appends; query
refresh and invalid arguments preserve it. Reads are nonconsuming and return
total size even for a truncated buffer. IDs are ordered a < b. Native slot and
generation map to engine IDs; removed collider mappings survive until collision
detection emits stop events, then retire. Reusing a native slot cannot alias
the removed body. Normal body operations still reject removed IDs. All state
is dimension/world-local, with no changes to the 3D bridge or solver.

This stream intentionally retains actual intra-tick transitions. It does not
synthesize Stay, merge ECS pair lifecycle state, or dispatch managed callbacks.
Endpoint contact point/normal/impulse data remains in `Contacts`; event-only
swept sensors have no invented geometric contact. The D2 single-commit and
mixed-owner orchestration must consume both streams before dispatch.

## Commands and observed results

All final commands below passed. Logs are linked next to each result; only
trailing whitespace was normalized for repository checks.
Shell commands run from the suite root. Provider archive/pin/serial enhanced-
determinism settings are unchanged from D3a. Rust archive is uninstrumented.

| Command | Outcome |
|---|---|
| `python3 tools/test_physics2d_surface.py` | [GCC warnings-as-errors](pair-events/native-gcc.txt): original 100 independent world-pair fixture, expanded surface and no-provider stub all pass. |
| `python3 tools/test_physics2d_surface.py --sanitize` | [Clang ASan/UBSan/leak detection](pair-events/native-sanitize.txt): same final fixtures pass, including 64 cycles removing both endpoints and immediately reusing native slots. |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Engine build](pair-events/engine-build.txt): native/Beef/managed runtime/language service pass; manifest generated, 731 bindings regenerated, ABI `7d53a43cda9c2060`, Beef relinked. Internal provider addition produces no tracked C# binding diff. Existing SDK/Beef/audio-development-package warnings remain. |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host scene test](pair-events/scene-test.txt): new actual Beef event ABI gate and existing provider/lifetime/project-setting/load-unload checks pass; `D3a RESULT PASS`. Intentional missing-provider diagnostic. No full D3b PASS claim. |
| Same launcher/project with `--headless --frames 9000` | [Unchanged D1 baseline](pair-events/baseline-headless.txt): `D1 RESULT PASS`, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy true, Start once and Destroy. |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Standalone player build](pair-events/player-build.txt): pass. |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](pair-events/exporter-build.txt): pass, zero warnings/errors, using `/home/zerker24/.local/share/Tallow/dotnet/11.0.100`. Selected with the existing `tools/dotnet_sdk.py` helper. |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-events-eydd2och/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed Linux export](pair-events/export-packed.txt): pass, bundled .NET runtime and native provider. Fresh output directory; no replacement. |
| From export: `./SuiteBaseline3D --headless --physics2d-test` | [Packed scene/Beef ABI checks](pair-events/packed-scene-test.txt): same new event gate plus D3a conformance pass. |
| From export: `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](pair-events/packed-baseline.txt): pass. |
| `git diff --check`; staged diff/whitespace review; baseline ancestry; local Markdown link validation | Pass. No tracked fixture bytes changed after removing only launcher's generated local `engine` line. |

New native assertions cover: a 400 m/s CCD ball crossing a thin sensor entirely
within one fixed tick (two ordered events, zero endpoint contacts), repeated
post-solve/query refresh preserving it, nonconsuming/truncated buffers, invalid
step/buffer arguments, next-tick replacement, follower enter/exit without extra
integration, a solve-produced solid contact removed by follower refresh,
canonical IDs, independent worlds, solid versus sensor flags, removal flags,
one/both endpoints removed and native slot reuse. Beef and packed-player checks
verify the 20-byte event ABI through the real provider contract.

During verification, the follower test initially reported a third legitimate
solid pair: the earlier 400 m/s projectile's speculative envelope reached the
follower. GDB showed the extra pair's exact IDs/solid flag. Parked the projectile
at x=100 with zero velocity before the separate follower scenario; no provider
behavior changed to satisfy the test. Final GCC and sanitizer fixtures include
this isolation. Initial direct system `dotnet build` failed with exit 155 because
PATH's SDKs lacked released 11.0.100; existing engine SDK selection resolved it.
Initial packed launch used `TallowPlayer`, but export names the executable
`SuiteBaseline3D`; inspected package contents and reran the actual executable.
These setup errors were corrected before claiming the final passes.

## Remaining D3b gates and preservation

The [main remaining-gates list](execution.md#remaining-blockers-to-completing-d3b)
still applies. Dedicated ECS Rigidbody2D/Collider2D/joint authoring is absent.
TransformData has no owner policy, PhysicsWorld.Step directly writes shared
Transform, Scene steps the worlds separately, and the 3D backend contract lacks
motion-change/post-solve contact-refresh support. Jolt Step(0) is not collision
refresh. No mixed-GameObject teleports/parenting/off-plane pose or per-channel
single-writer conformance has passed. ECS endpoint/event lifecycle merging,
managed component/query APIs, new component scene/prefab/project persistence,
editor debug drawing and full feature-by-feature host conformance are unfinished.

Linux x64 Debug/JIT packed player coverage only. No interactive editor or
non-Linux/AOT/combined-Rapier3D runtime, network enrollment or determinism claim.
The supported matrix remains pending at D13a, which was not started.

Source `tallow-dev` remains dirty `dev`, ahead 4, at the reviewed pin; tracked
binary diff SHA-256 remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
No source/Rapier/compiler worktree was edited. Only this suite worktree and
Desktop roadmap were intentionally changed.

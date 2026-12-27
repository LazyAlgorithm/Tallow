# D3a: planar world integration

Rapier2D is integrated through `PhysicsBackend2D` and `PhysicsWorld2D` in
`Engine/src/Physics/PhysicsWorld2D.bf`. The contract uses XY Vector2 positions,
scalar radians, box/circle shapes and the shared Static/Kinematic/Dynamic motion
enum. It exposes creation/removal, pose, gravity, stepping, query/contact refresh,
current pair state and closest nonsensor ray queries. No 3D poses or flattened
3D shapes cross this boundary. The production C ABI is
`native/tallow_physics2d.{h,cpp}`; Beef implementation is
`Engine/src/Physics/Backends/Rapier/Rapier2DPhysicsBackend.bf`.

The same registry feeds Project Settings and `ProjectConfig.tconfig`:

```text
physics2d "Rapier2D"
physics3d "Jolt"
```

Empty/missing `physics2d` keeps legacy compatibility and selects the first
available planar provider. An explicit unavailable ID is retained, reports an
availability error and creates no planar world. It never selects a 3D provider.
The settings combo displays an unavailable explicit choice rather than implying
that a different provider is active. `--physics2d Rapier2D` overrides this run
without rewriting the file. Changes take effect on the next play/load; already
running worlds retain their provider.

`Scene.StartPlay` makes an independent planar world before component Awake.
`Tick.Physics` advances it once with `Time.FixedDeltaTime` in the existing Flecs
pipeline, alongside the scene's independent 3D world. Stop disposes it after
component teardown, repeat stop is harmless, and restart creates an empty world.
SceneManager transitions stop/load/start; direct serializer Clear while playing
also replaces the world. The destructor stops before Clear so its resume-playing
behavior cannot allocate an orphan world. Additive objects continue to use the
owning scene's worlds, following existing engine ownership.

Body IDs are process-wide monotonic, zero-invalid and never reused during a
process run. Each world validates membership; old, deleted and cross-scene IDs
fail. No component/Transform ownership, ECS physics data, managed binding or
callback API is claimed here. D3b/c implement those against this boundary;
the D3a fixture creates bodies directly through it and observes current pairs
after the real scene's fixed tick. Existing 3D feature bits are not advertised
for planar components. PhysicsWorld2D saves and restores its exact state (`SaveState`/`RestoreState`) for lockstep.

## Build and distribution

Verified host: Linux x64 only. Both precisions and dimensions remain separate;
the existing Rapier3D option/archive is independent. From the suite root:

```sh
python3 tools/build_rapier2d.py --source /home/zerker24/rapier-src
./build.sh --config Debug --jobs 8 --skip-shaders
```

`--source` is optional; it is a read-only clone source. The builder creates
`build/rapier2d-source`, checks the shared Rapier pin, applies the existing binding
patch and the planar material-cache fix described in
`third_party/rapier2d/README.md`, and runs Cargo with the committed lock. The
selected f32, enhanced-determinism, four-lane default SIMD, serial build matches D3.
Generated archive, headers and dependency/Rust-runtime notices go into ignored
`third_party/rapier2d/prebuilt/linux-x86_64`. Rust docs must be installed to
collect notices from the actual build toolchain. No upstream/source checkout is
edited. CMake embeds archive objects in `tallow_native`, keeping player/export
link lists complete; source-local dimension macros allow both bridges to compile.
The existing license generator includes the dependency and actual Rust runtime
notices in `THIRD_PARTY_LICENSES.txt`, already copied by engine/game packaging.

Without a supported archive, or with `-DTALLOW_RAPIER2D=OFF`, the native stub
links but the provider stays unlisted. Reconfigure/rebuild native and relink Beef
after changing this option/archive; Beef alone does not track native archive
changes. Windows/macOS/mobile/web providers remain unlisted until their native
build/runtime gates pass. This host gate does not claim support on those targets.

## Refresh and remaining surface

The pinned full collision refresh can consume newly inserted bodies' change
flags before integration. Query refresh preserves those flags. Production
`RefreshContacts` therefore explicitly returns false before the first step and
while new bodies await integration, including late insertion. After solve it
supports zero-integration kinematic pose/contact/query refresh, verified under
sanitizers. Callers must check its result. Full D3b mutation/type/enable/joint,
teleport/parent and mixed-owner conformance is still pending.

No cross-platform determinism, snapshot restoration, parallel stepping or full
2D feature coverage is inferred from host tests. Interactive editor settings
clicks and all non-Linux target runs remain pending; selector setters, disk
serialization and real scene transition behavior are tested headlessly.

Executed commands and evidence: [D3a verification](evidence/d3a/execution.md).

## D3b provider checkpoint (incomplete)

The planar contract now also provides configured box/circle/capsule bodies,
velocity/forces, sleep, CCD, body-type changes and kinematic targets, masked
ray/overlap/cast queries, typed endpoint contacts, five joint types and debug
line extraction. These are provider primitives; ECS authoring, shared Transform
ownership, C# surface and persistence remain unfinished. Run native host checks
with `python3 tools/test_physics2d_surface.py --sanitize`.

`SetCollisionFilter` replaces a live body's planar membership and mask without
recreating it or its joints. Queries use the updated membership immediately,
independently of the physical pair mask. Contact transitions publish on the
next solve/contact refresh, retaining earlier transitions in that tick. An
unchanged filter preserves sleep; changing a support's filter lets the next
solve wake its former contact peer. All 32 bits and zero are valid. Call only
on the main thread between solves; stale/foreign handles fail. See
[live filter verification](evidence/d3b/live-filters.md). Project layer-table
mapping and authored component synchronization remain pending.

`SetFriction` and `SetRestitution` edit independent live coefficients on existing
colliders. Friction accepts finite nonnegative values; restitution accepts [0,1],
matching creation. Other state, joints, queries and ordered events survive; the
average combine rule is retained. Repeated equal assignments preserve sleep.
Changed values force combined contact coefficient recomputation and wake existing
contact peers on the next solve. This requires the planar provider's material
change flag patch: the original pin could recycle stale contact coefficients.
The patch is separate from the shared binding-only patch and does not change the
Rapier3D build. See [live material verification](evidence/d3b/live-materials.md).
Authored material assets, combine-rule authoring and managed APIs remain pending.

`PhysicsWorld2D.PairEvents` exposes ordered start/stop transitions from the last
successful solve plus subsequent contact refreshes. A swept sensor may start
and stop within a tick with no endpoint overlap; use this stream alongside
`Contacts`, rather than deriving every event from endpoint snapshots. Reads
are nonconsuming and support buffer sizing/truncation. Query refresh leaves
the stream unchanged; contact refresh appends new transitions; the next valid
step replaces it. Invalid calls preserve it. Canonical body IDs survive removal
as historical event IDs, but remain invalid for body operations. Native collider
generations distinguish removed bodies from immediately reused slots, and their
temporary ID mappings retire after detection. No Rapier handle escapes.

Repeated refresh does not itself duplicate transitions; actual enter/exit/enter
changes in one tick remain ordered. This is provider event data, not ECS pair
lifecycle diffing or managed callback dispatch. Consumers still need to combine
this stream with endpoint contact data and committed ownership before dispatch.
The new primitive and its coverage are recorded in
[pair-event verification](evidence/d3b/pair-events.md).

Full contact refresh is also guarded while motion changes or inserted joints
await integration. The accepted D2 follower/pose policy is not implemented by
this checkpoint. See [D3b evidence and remaining gates](evidence/d3b/execution.md).

## All-hit planar rays (D3b checkpoint)

`PhysicsWorld2D.RaycastAll` and `tn_physics2d_ray_all` return all intersected
colliders sorted by distance, then body ID for exact ties. A short buffer receives
the nearest prefix; the return value is the full count. An empty buffer counts
hits, a miss returns zero, and invalid inputs/provider errors return -1 without
writing the buffer. Origins inside a solid collider hit at distance zero. The
query requires a unit direction, finite positive range and finite endpoint.
Membership masks, sensor inclusion and world-local body exclusion follow the
existing detailed ray pattern, independently of physical pair masks. Query
refresh observes insertions, teleports, filter/sensor changes and removals without
integrating or consuming pair events. Current native implementation collects and
sorts all hits with temporary allocations, including for count-only queries; it
is not an allocation-free managed NonAlloc API. One collider per body remains
the provider limitation. See [coverage and remaining work](evidence/d3b/ray-all.md).
Managed Physics2D queries, authored colliders, persistence and ownership remain
unfinished.

## Real provider conformance on Linux x64

`--physics2d-test` runs the original engine suite. It defaults to Rapier2D.
The test selector supplies the provider explicitly. The suite also checks the
legacy Rapier2D default.

For normal play, choose Rapier2D or Stampede2D under File > Project Settings >
2D Physics. The choice is saved as `physics2d` in `src/ProjectConfig.tconfig`
and applies the next time Play starts. An empty setting selects the first
available planar provider (Rapier2D on Linux x64). An explicit unavailable
provider leaves the scene without a 2D world and is retained in the file.
`--physics2d Stampede2D` or `--physics2d Rapier2D` overrides selection in the
editor and game for the current process. The independent 3D setting uses
`physics3d` or `--physics3d`.

From the Tallow root with the native dependencies already built:

```sh
export PATH="$HOME/.dotnet:$PATH" TALLOW_ROOT="$PWD"
BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -clean -verbosity=minimal
dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet
launcher="$PWD/build/Debug_Linux64/TallowLauncher/TallowLauncher"
work=$(mktemp -d)
for provider in Rapier2D Stampede2D; do
  cp -a tests/fixtures/2d-suite-baseline "$work/baseline-$provider"
  "$launcher" --game --project "$work/baseline-$provider" --headless \
    --physics2d-test --physics2d-test-provider "$provider" || exit 1
done
```

Run the original C# JIT scenes with the same provider selector. The launcher
prints the selected provider, and the probes report their result in the log.

```sh
for provider in Rapier2D Stampede2D; do
  project="$work/mixed-$provider"
  cp -a tests/fixtures/2d-suite-mixed "$project"
  dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll \
    --project "$project" --engine-root "$PWD" || exit 1
  for scene in MixedAuto3D MixedPlanarOwner MixedRuntime MixedLifetime; do
    "$launcher" --game --project "$project" --scene "Scenes/$scene.tscene" \
      --headless --fixed-step --frames 9000 --physics2d-test-scene \
      --physics2d-test-provider "$provider" || exit 1
  done
done
```

The two actor scenes each report 15 checks. MixedRuntime reports 170 actor
checks and 168 world-isolation checks. MixedLifetime reports 267 checks.
Each probe must report `RESULT PASS` and zero failures.

## Local release gate on Linux x64

Build the Linux native archive with `cmake --build build/native --target tallow_native`,
then repeat the clean Beef workspace build above for Debug and Release. Build
the desktop player with
`BeefBuild -workspace="$PWD/Player" -config=Release -platform=Linux64 -clean -verbosity=minimal`.
Use `--stampede2d-adapter-test` for the registered Stampede adapter and
`--tilemap-test --physics2d <provider>` for each provider's tilemap suite.
Run the authored scenes listed above and Playable2D, Callbacks2D and
Baseline3D for both providers. Inspect each probe's reported result.

From the Stampede2D root, run
`BeefBuild -workspace="$PWD" -config=Release -platform=Linux64 -clean -verbosity=minimal`,
then run `build/Release_Linux64/Example/Example` with `--test-all`,
`--test-tallow-contract`, `--test-mt-parity`, `--test-rollback`,
`--test-snapshot-fuzz` and `--golden-hash --check` as separate checks.
Verify the generated distribution with `python3 tools/amalgamate.py --check`.
The pinned vendor source and license must match the originals listed in
`third_party/Stampede2D/PROVENANCE.md`.

For the Release benchmark, choose a local copy of a project fixture and run
each provider on the same host and CPU. The benchmark uses 60 Hz simulation,
metres, kilograms and identical scene geometry. It records warmed tick
latency and glibc allocation calls, then samples process RSS and thread count
after repeated scene Play/Stop. The allocation sample counts calls and the
playback sample covers the engine lifecycle without a graphics device.

```sh
cc -std=c11 -O2 -fPIC -shared tools/physics2d_release_alloc.c -o "$work/alloc.so"
for provider in Rapier2D Stampede2D; do
  LD_PRELOAD="$work/alloc.so" build/Release_Linux64/TallowLauncher/TallowLauncher \
    --game --project "$work/baseline-$provider" --headless --physics2d "$provider" \
    --physics2d-release-bench --physics2d-benchmark-match-budget || exit 1
done
```

With the match flag, Rapier uses one substep with eight PGS and three
stabilization iterations, matching Stampede's configured iteration counts.
The solvers use different algorithms, so the counts are a nominal budget.
Omit the match flag to measure the settings used in normal play.
The Stampede result includes lookup cost for 50,000 bodies.

The local gate covers Linux x64. The platform matrix has its own release
gate. Tallow exposes Stampede's rigid planar world and keeps its state in
memory for the current Play session. Upstream determinism and snapshot
tests cover the Stampede library. Tallow does not expose Stampede
snapshots, rollback, replication, soft bodies, cloth, fluids or fracture.

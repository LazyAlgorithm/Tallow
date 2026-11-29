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
for planar components. PhysicsWorld2D has no network snapshot enrollment/API.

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

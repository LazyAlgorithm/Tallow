# D3: select Rapier2D

Select Rapier2D for the future Tallow 2D provider. The isolated native bridge
passes on the Linux x64 development host. No required D3 capability remains
failed, so the conditional Box2D fallback was not run. This decision does not
register a provider, change the project selector, or implement D3a/D3b.

## Pin and reproduction

Engine baseline `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`; spike starts
from D2 `bb5a2c66c6e901c944705a280a7d619922c9b54a` on `feature/2d-suite`.
Use the existing Rapier C binding pin `475caa3ff4646fd9a796b67d14116256f4962bc7`,
version `0.36.1+c.0`, with the existing binding-only
[query-refresh patch](../../third_party/rapier/bindings-changes/0001-query-refresh-and-contact-summaries.patch).
Rapier's solver sources are unmodified. Build configuration: 2D, f32, static,
release, four-lane SIMD, `enhanced-determinism`, **serial** (parallel disabled).
This spike uses Cargo's default release profile, not the 3D builder's fat LTO
override. The committed fixture Cargo.lock freezes transitive dependencies;
it includes the larger upstream workspace's optional packages.

From the suite root:

```sh
python3 tools/spike_rapier2d.py --source /home/zerker24/rapier-src
/usr/bin/time -v build/d3-rapier/fixture
CXX=clang++ python3 tools/spike_rapier2d.py --source /home/zerker24/rapier-src --sanitize
```

Omit `--source` to clone upstream instead. All source/build writes go under
ignored `build/d3-rapier-source` and `build/d3-rapier`. The existing source
checkout is cloned without carrying its dirty changes. Rust/Cargo 1.100.0,
CMake 4.3.0, Ninja 1.13.2, GCC 16.2.1 and Clang 22.1.8 were used on the
Ryzen 9 7900X Linux x64 host. The C++ bridge exposes a small opaque-world C ABI
with XY positions, hiding Rapier handles from the fixture. Its fixed slots and
abort-on-error behavior are test scaffolding, not the production world contract.

## Executed capability gates

| Capability | Evidence |
|---|---|
| Native C ABI / dimension checks | `r2CheckAbi` validates dimension, scalar/vector/pose sizes and feature ABI before world creation; strict C++ warning build passes. |
| Gravity / fixed stepping / solid contacts | Ball starts at (0,3), dt=1/60, gravity=(0,-9.81); tick 30 y=1.763532; tick 240 y=0.249930 on floor top y=0; active floor contact asserted. |
| Trigger | Ball crosses sensor at y=1.5; narrow-phase overlap diff yields exactly one enter and one exit; the sensor does not stop the fall. This tests pair state, not future managed event dispatch. |
| Ray | Downward ray from (0,4) excludes sensors, identifies ball, asserts expected surface distance within 0.01 m. |
| D2 zero-integration refresh | After solving, teleport a kinematic follower into/out of sensor and floor; `r2DetectCollisions` refreshes overlap, active contact and ray state without changing the ball's pose. Another 30 solve/follower-move/refresh cycles verify dynamics continue. |
| Local replay / ownership | All 100 fresh worlds produce the same 240-sample ball-Y trajectory hash `e83d3f79c7672d99`. Snapshot allocation/data/free passes (4,526 bytes per final fixture snapshot). |
| Disposal | Each world owns its bodies/colliders and is freed through `r2FreeWorld` by the fixture RAII guard; 100 complete cycles pass. Clang ASan/UBSan with LeakSanitizer enabled reports no errors. Rust internals are not instrumented, so this is not exhaustive Rust memory validation. |

Important pin-specific lifecycle constraint: calling `r2DetectCollisions` on a
new world **before its first dynamics step** consumed new-body changes and left
the ball at y=3. The pinned collision pipeline clears body change flags after
handling user changes without island registration. Use the existing
`r2RefreshQueriesForBodies` for initial/pre-solve query synchronization, preserving
those flags; reserve full contact refresh for post-solve followers. That sequence
passes. D3a/D3b must preserve this ordering and test late insertion, enable/type
changes and joint edits; this spike does not certify arbitrary pre-solve full
refresh. Kinematic/fixed pair detection also requires explicitly enabling
`R2_COLLISION_TYPES_KINEMATIC_FIXED`; Rapier's default mask excludes it.

The first compile exposed two incorrect spike field names (`sensor`/`len`);
corrected to the pinned header's `isSensor`/`count`. The initial GCC sanitizer
link failed because `/usr/lib64/libasan.so.8.0.0` is absent; Clang's runtime works.
These failures and the configuration corrections are not backend capability
failures after correction.

## Available surface and production limits

Pinned `bindings/c/include/rapier.h` exposes dynamic/fixed/position- and
velocity-kinematic bodies; gravity, forces, damping, sleep, CCD; balls, cuboids,
capsules, segments, polygons/meshes and compounds; materials and interaction
groups; collision/sensor state and event collectors; rays, point projections,
overlaps and shape casts; impulse/multibody joints, limits/motors; debug geometry;
trusted-world snapshots; and world destruction. These are **source inventory**,
not D3 runtime conformance results. D3b must validate the required shapes, joints,
filters, CCD, sleep, materials, contact details and error paths. D3c owns C#
callbacks. Refreshed overlap state must be merged with integrated swept events
without losing transient contacts or dispatching duplicate events.

## Targets

| Target | D3 status / build path |
|---|---|
| Linux x86_64 | Built and executed with GCC; Clang sanitizer build/execution passed. Native static Rust archive linked into C++ executable. |
| Windows x86_64 | Pending. Use same crate/features/lock with `--target x86_64-pc-windows-msvc`; link Rust Windows system imports as the existing 3D integration does. No archive built or Wine/native execution claimed. |
| macOS x86_64 / arm64 | Pending. Native Cargo target plus matching C++ toolchain, deployment target 12.0, and required Apple frameworks. No archive or runtime verified. |
| Web / Android / iOS | Pending; Rust/C ABI and engine toolchains/package support need separate work. No provider availability claim or fallback inferred. |

The committed runner is a Linux host spike. It is not a cross-platform packaging
tool. Normal engine builds do not depend on it or advertise Rapier2D. Keep
production availability gated on shipped per-target archives and conformance;
D13a's clean-build/export/runtime matrix remains open.

## Memory and performance

One measured uninstrumented run: 240 step + pose + trigger-query iterations
0.217 ms total (~0.90 microseconds/iteration); 100 complete worlds plus additional
refresh/restart checks finish in 0.02 s wall time with peak process RSS 8,652 KiB.
The static archive is 51,276,348 bytes; unstripped fixture executable 17,132,712
bytes. Snapshot size (4,526 bytes) measures serialized state, **not live heap**.
RSS includes executable, allocator and runtime; it is not incremental per-world
memory. Tiny four-body fixture, one run, no statistical confidence or production
throughput claim. Production stack/tilemap/CCD/query workloads and comparative
Box2D profiling remain future measurement work, not required D3 gates.

## Threading and deterministic replay

Use one owning simulation thread per world and defer callbacks/mutations until
step completes. The C bindings guard world read/write access; locks do not make
gameplay mutation during queries/step a supported engine schedule. This serial
build starts no Rayon pool. Parallel stepping is available as an optional crate
feature; it is not selected or measured here. Never inherit the 3D README's
parallel/hash claims as 2D evidence (its older determinism paragraph and current
threading section also describe different configurations).

`enhanced-determinism` and four-lane SIMD are a starting configuration, not a
cross-platform lockstep guarantee. The measured hash covers ball Y only, fresh
worlds, one host/build; it is not a full-state or snapshot-restore replay test.
Keep insertion/removal order, fixed dt, input order, ownership, compiler, feature
set and dependency lock stable. Snapshots are trusted bytes for an identical
build only; they need engine entity/handle remapping and replay callback
suppression. Cross-OS/architecture/compiler hashes, restore/continue tests and
parallel thread-count comparisons are pending. Do not advertise predicted or
lockstep 2D enrollment until those gates pass.

## License notices and maintenance

Rapier and its C bindings are Apache-2.0: retain
[the full license](../../third_party/rapier/LICENSE) in distributions, attribution,
and applicable upstream notices; identify the existing binding patch. The
locked build dependency inventory is in
[dependencies.txt](evidence/d3/dependencies.txt), including build/proc-macro
dependencies. [THIRD_PARTY_NOTICES.txt](evidence/d3/THIRD_PARTY_NOTICES.txt)
retains packaged license/notice texts and records the Apache election for the
few registry packages omitting license files. Preserve both with any distributed
spike binary. Runtime dependencies include Apache-2.0, MIT/Apache alternatives,
Zlib and Unicode-3.0 terms; SIMD libraries offer Zlib/Apache/MIT choices.
The upstream workspace lock includes unused dependencies; it is not a shipped
dependency list. Rust standard-library/runtime distribution notices must also
be included when packaging a production static binary. D3 ships source and
evidence only; no archives or binaries committed.

Maintenance: reuse the 3D upstream pin, patch review, licensing process and Rust
CI toolchain, but keep distinct 2D archives, ABI checks, handles and conformance
tests. Pin upgrades require regenerating the dependency lock/notices, rebasing
the binding patch, rerunning this fixture and the target/replay matrix. The
binding patch already supports r2 symbols; no new upstream patch was needed.
Rust is required for maintainers/CI, not intended for ordinary release users.
Future packaging/build automation must add dimension selection without
overwriting 3D headers/archives. Box2D would add an independent dependency,
bridge and validation path; no current D3 blocker justifies that burden.

Raw build, execution, dependency and sanitizer output:
[D3 evidence directory](evidence/d3/).

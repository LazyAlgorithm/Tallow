# D3b checkpoint — Jolt endpoint contact probe

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`6e57a967a311643542f4809d3476eace3da210fc`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and
[previous step-phase checkpoint](step-phases.md). Source worktrees were not
written. No setup needed.

**D3b remains incomplete and unchecked.** This proves a current-pose Jolt
rigid-body geometry operation without a second integration. It does not
implement full follower refresh, swept-event reconciliation, authored planar
components, persistence, managed APIs or the pose coordinator. Scene retains
its existing schedule. No other checklist item started.

## Implementation

`PhysicsBackendWorld.ProbeBodyContacts` is an optional internal provider operation;
Jolt implements it through `native/tallow_contact_probe.{h,cpp}`. Rapier3D returns
unsupported (`-1`) through the default implementation. No C# exposed API added.
The native source builds in the existing Jolt C++ support object target, with
Jolt's matching defines and RTTI disabled. It uses the pinned joltc wrapper
layout, as does existing soft-body support.

The probe reads a source body's current broad-phase bounds, expands them by
world speculative tolerance, then runs actual body-versus-body narrow phase on
candidate pairs. It applies simulation broad-phase/object layers, collision
groups, rigid motion eligibility and simulation shape filters (including nested
compound children), independently of public query masks or debris exclusions.
It uses simulation shape ordering, relative center-of-mass transforms, settings,
internal edge handling and any registered custom body collision function.

Output is a sorted buffer with one deepest geometric hit per body pair, 64-bit
object identities, point on source body A, normal from A to B, signed penetration
depth, relative normal speed and sensor status. Negative nonsensor depth means
speculative proximity; sensors have no speculative shell. Includes sleepers
without waking them. The return value is the full required count, including
when output is truncated; invalid world/body/buffer returns `-1` without writing.
IDs are world-local and can numerically alias in independent worlds.

This operation does not integrate, move bodies, apply impulses, evaluate contact
listener validation/material overrides, call listeners, alter the solver cache,
consume legacy contact records or dispatch events. It is geometric endpoint
data, **not a contact constraint or complete contact/cache refresh**. The
engine's current contact listener accepts geometry, but future listener policy
must be considered by reconciliation. Call on the main thread between Update
calls with structural/body mutation excluded; no concurrency claim. Soft bodies
are excluded. Static/static and ordinary kinematic/static pairs remain excluded
by normal Jolt motion rules; follower eligibility/diagnostics are still future
coordinator work.

## Executed gates

All final commands returned 0; raw logs have trailing whitespace normalized.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean registered worktree, correct branch/ancestry PASS |
| `python3 tools/test_physics_contact_probe.py` | [GCC native gate](contact-probe/native-gcc.txt) PASS, warnings as errors |
| Same command with `--sanitize` | [Clang ASan/UBSan/leak gate](contact-probe/native-sanitize.txt) PASS; Jolt/JoltC archives remain uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full host build](contact-probe/engine-build.txt) PASS: native/Beef/managed/language service; 731 bindings regenerated at ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Direct launcher build](contact-probe/beef-build.txt) PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](contact-probe/scene-test.txt) PASS, including `D3b contact-probe RESULT PASS`, previous D3b and D3a gates; deliberate Missing2D diagnostic expected |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](contact-probe/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final sequential player build](contact-probe/player-build-final.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-probe/exporter-build.txt) PASS; existing tools/dotnet_sdk.py selected SDK |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-contact-probe-jaxehd2n/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](contact-probe/export-packed.txt) and [final replacement](contact-probe/export-packed-final.txt) PASS; replacement limited to this session's output |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](contact-probe/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](contact-probe/packed-baseline.txt) PASS |
| `python3 -m py_compile tools/test_physics_contact_probe.py`; C11 header include syntax check; source/staged review and whitespace checks; local Markdown links and baseline fixture bytes | PASS |

Native tests prove repeated probes preserve byte-identical serialized Jolt world
state with pending force/torque, moving and sleeping bodies and populated solver
contact caches, with no validation/add/persist/remove listener calls. Cover
post-solve pose changes, enter/exit endpoint geometry, reciprocal normals/source
points/speed/depth, nonsensor speculative versus sensor exact overlap, sleepers,
count/truncation/error buffers, simulation layer and collision-group filtering,
shape and compound-child filtering, rigid motion eligibility, compound pair
deduplication, rotated boxes with overlapping AABBs but separated surfaces,
translated center-of-mass shapes at large coordinates, triangle mesh contact,
removed/reinserted/destroyed/reused handles and live independent worlds with
aliasing numeric IDs. Repeated world disposal passes sanitizers.

The real Beef ABI gate covers scales 1 and 0.01, 64-bit identities and all struct
fields, disjoint engine world groups, independence from the last query's group
selection, unchanged pose/velocity/sleep, late pose changes, stale IDs and Clear.
A real trigger step still produces its original enter/exit through the legacy
collector after probing. This verifies noninterference; it does not yet replace
or reconcile that collector's endpoint state.

Initial native test used the wrong pinned compound factory name; corrected after
header inspection ([diagnostic](contact-probe/initial-native-build.txt)). Initial
Beef test used reserved keyword `repeat` as a loop variable; renamed it
([diagnostic](contact-probe/initial-beef-build.txt)). Both final gates passed.
An initial C11 check compiled the header as a main translation unit and rejected
`#pragma once` under `-Werror`; checking a C translation unit that includes the
header passed. No solver/provider fix was required by the tests.

The initial player build overlapped full host binding regeneration. The build
script temporarily removes the generated Beef wrapper file before reflecting
the API (`tools/build.py`); the player compiled during that interval. Initial
packed physics gates passed but the [baseline](contact-probe/initial-packed-baseline.txt)
raised managed API version exceptions and lacked a PASS marker despite process
exit 0. Rebuilt the player sequentially after generation, re-exported only this
session's temporary output, and reran both packed gates with explicit PASS-marker
and no-exception assertions. No runtime/API source fix was needed. Future
sessions must finish the full build before starting Player compilation.

## Exact remaining work

1. Use the probe to implement **complete** Jolt follower endpoint refresh and
   ordered swept/CCD plus endpoint reconciliation. Preserve transient pairs,
   replace stale follower endpoint records, handle sleep/removal/filter/compound
   changes, avoid duplicate enter/stay/exit and expose error/failure behavior.
   Decide how refreshed geometry and next-step solver cache invalidation interact;
   the probe intentionally does not modify that cache. Add equivalent Rapier3D
   support or reject unsupported mixed-owner configurations explicitly. This
   checkpoint does not close the 3D follower-refresh prerequisite.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime lifecycle,
   registration, enable/disable/structural handling, authored body/object mapping,
   shape validation and project-layer integration on mixed GameObjects.
3. Persist shared Transform ownership with D2 scene/prefab schema/migration gates.
   Integrate prior prepare/solve/readback phases, owner/math, effective-motion and
   contact primitives into Scene's single pose commit. Resolve authority at tick
   start; failures cannot transfer it. Acknowledge committed Transform versions,
   queue post-capture edits, reset interpolation/rollback history on transitions,
   preserve teleport velocity and validate parent inverses/shear.
4. Apply follower type/targets each tick and test real same-GameObject dual bodies
   under both owners: teleport, parenting/reparenting, moving ancestors,
   singular/sheared parents, off-plane pose and unsupported joint behavior.
5. Capture ECS contacts after the last refresh and map body IDs to authored
   GameObjects; managed component/action/query APIs with public degree conversion,
   generated bindings, diagnostics and debug drawing. D3c callback dispatch stays
   separate. Test scene/prefab/project persistence, references/migration/reload,
   authored feature conformance, independent mixed worlds and standalone exports.

Linux x64 Debug/JIT packed coverage only. Normal runtime uses Jolt + Rapier2D +
Rapier3D stub. No combined real Rapier3D engine, interactive editor, loose export,
NativeAOT, networking/replay or non-Linux claim. Full supported matrix remains
pending at D13a. No next item started.

Removed only launcher's generated engine-path line; every tracked baseline
fixture byte matches HEAD. Source dirty dev fingerprint remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Source/compiler/Rapier worktrees intact. Desktop roadmap records local commit ID.

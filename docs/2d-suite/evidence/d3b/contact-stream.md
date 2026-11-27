# D3b checkpoint: ordered Jolt rigid solver pair stream

Status: verified implementation portion, 2026-11-27; **D3b remains open**.
Resumes the [contact-probe checkpoint](contact-probe.md) at suite commit
`1d5d4d1e99eb2f78283b9bb4cd3691efbccab6e9`, on the registered
`feature/2d-suite` worktree descended from the reviewed engine pin
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`. No setup or source-worktree edits.

## Implemented scope

The existing Jolt listener now composes an optional `TnRigidContactStream`.
`PhysicsBackendWorld.EnableRigidPairEvents/RigidPairEvents` exposes its internal
32-byte `PhysicsRigidPairEvent` ABI. Other backends explicitly return unsupported.
No C# gameplay API, component authoring, Scene schedule or Transform writer changes.

The stream records starts and stops in callback order, canonicalizes full body
IDs and 64-bit object identities, and counts distinct subshape pairs so compound
manifolds and repeated/persisted callbacks do not duplicate body-pair transitions.
Last-subshape removal retains identities after body destruction. A mutex protects
membership and ordered append on job threads. Ordering between unrelated pairs
is deliberately unspecified, not a deterministic replay guarantee.

Enablement is independent of legacy `contactEvents`, and defaults off. Disabled
callbacks and tick starts return without taking the stream mutex. Reads do not
consume data, integrate, wake bodies or change the solver cache. A read returns
the total available count even with a short buffer; disabled/invalid reads return
-1. BeginContactStep replaces only the event buffer, retaining membership. Clear
and successful exact restore reset transient membership/events while retaining
enablement; failed null restore preserves them. Repeating the current enable
selection is a no-op. Direct native users must reset after restore/rebuild.

This is a **raw solver-cache stream**, not gameplay contact reconciliation.
Jolt removes cached sleeping contacts even when exact geometry still overlaps;
that removal must be combined with endpoint probes before producing gameplay
Exit. Enable before the first solve: previously sleeping overlaps are not seeded
by enabling alone. Legacy gameplay enter/stay/exit collection remains independent.
The stream mirrors its rigid trigger selection (excludes sensor/sensor and
sensor/static pairs), and never emits soft-body contacts. It does not refresh
followers, modify solver caches, map authored ECS bodies or dispatch callbacks.

## Executed checks

All final checks passed on Linux x64; raw logs have trailing whitespace normalized.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; baseline ancestry check | Clean registered feature/2d-suite at the checkpoint above |
| `python3 tools/test_physics_contact_stream.py` | [GCC warnings-as-errors](contact-stream/native-gcc.txt) PASS |
| Same command with `--sanitize` | [Clang ASan/UBSan/leak checks](contact-stream/native-sanitize.txt) PASS; Jolt/JoltC archives uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial full build](contact-stream/engine-build.txt) and [final build](contact-stream/engine-build-final.txt) PASS; native, Beef, managed runtime and language service; regenerated 731 bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Initial host gate](contact-stream/scene-test.txt) and [final host gate](contact-stream/scene-test-final.txt) PASS, including new exact-restore reset checks and prior D3b/D3a gates; deliberate Missing2D diagnostic expected |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](contact-stream/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](contact-stream/player-build.txt) PASS, sequentially after full binding generation |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-stream/exporter-build.txt) PASS, SDK selected with existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](contact-stream/export-packed.txt) PASS; [exact temporary destination](contact-stream/export-output.txt) |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](contact-stream/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](contact-stream/packed-baseline.txt) PASS |
| Python py_compile, C11 include/32-byte layout syntax check, source/staged review and whitespace checks, local Markdown links, baseline fixture bytes and source fingerprint | PASS |

Native tests install the same stream class as a real Jolt listener. A 600 m/s
CCD bounce with four collision substeps produces ordered Enter/Exit in one
PhysicsSystem update with **zero endpoint contacts**. Independent live worlds
with aliasing numeric IDs retain independent buffers. Real compound-child
separation keeps one body-pair start and emits an exit only when the last child
separates. Physical layer exclusion removes the pair. A real sleeping dynamic
body produces a raw cache removal while the endpoint probe still returns overlap;
waking recreates solver membership. Repeated reads preserve byte-identical Jolt
snapshots. Tests cover removal/reused body generations, repeated enable, reset,
truncation, invalid buffers, repeated disposal, and synthetic reciprocal,
duplicate, compound and same-tick start/stop/reentry callback sequences. Eight
threads concurrently add/remove 800 distinct subshape pairs without duplicate
body-pair starts or unmatched stops. This is not a ThreadSanitizer claim.

The Beef gate exercises the actual composed soft/rigid listener and C ABI, with
legacy events enabled and disabled. Checks full-width identities, field layout,
nonconsuming reads/probes, no integration, retained legacy Enter/Stay/Exit,
persisted suppression, removal identity, Clear/reuse, explicit disable, null
restore rejection and populated-cache exact restore resetting abandoned events.
Initial compound test used a nonexistent pinned factory name; corrected to
`JPH_StaticCompoundShape_Create` after inspecting joltc.h. The
[initial diagnostic](contact-stream/initial-compound-build.txt) is retained.
No provider or runtime assertion fixes were required.

## Exact remaining work

1. Combine the ordered rigid stream with endpoint probes into complete Jolt
   follower reconciliation: preserve transient swept pairs; replace stale follower
   endpoints; reconcile sleep, removal, physical filters, compound/sensor changes
   without duplicate Enter/Stay/Exit; handle failures and listener eligibility.
   The stream's cache-removal events alone cannot determine gameplay exits.
   Establish next-step solver-cache invalidation after follower updates. Add
   equivalent Rapier3D support or explicitly reject unsupported mixed owners.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime lifecycle,
   registration, enabled/structural handling, authored object mapping, validation
   and project-layer integration beside existing 3D components.
3. Persist shared Transform ownership under D2 schema/migration rules. Integrate
   the prior prepare/solve/readback, owner/math, effective-motion and contact
   primitives into Scene's single pose commit. Resolve authority at tick start;
   failures cannot transfer it. Acknowledge committed versions, queue post-capture
   edits, reset interpolation/history on transitions and validate parent inverses.
4. Apply effective follower type/targets every tick and test real same-GameObject
   dual bodies under both owners: teleports retaining velocity, parenting,
   reparenting, moving ancestors, singular/sheared parents, off-plane pose and
   unsupported joint behavior.
5. Capture ECS contacts after the final refresh; map body IDs to authored objects;
   add common-pattern managed component/action/query APIs with public degrees,
   generated bindings, diagnostics and debug draw. D3c callback dispatch stays
   separate. Verify scene/prefab/project persistence, references/migration/reload,
   authored feature conformance, mixed-world isolation and standalone exports.

Coverage is Linux x64 Debug/JIT packed only. Normal engine/player use Jolt +
Rapier2D + Rapier3D stub; no combined real Rapier3D runtime, interactive editor,
loose export, NativeAOT, networking/replay or non-Linux claim. Full supported
matrix remains at D13a. D3b is unchecked; no other item started.

Removed only the launcher's generated local engine-path line; every tracked
baseline fixture byte matches HEAD. Source dirty-dev binary-diff SHA-256 remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Source/compiler/Rapier worktrees intact. Desktop roadmap records the local commit.

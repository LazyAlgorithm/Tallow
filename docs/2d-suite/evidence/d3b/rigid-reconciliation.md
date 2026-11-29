# D3b checkpoint: geometric rigid contact reconciliation

Verified implementation portion, 2026-11-27. **D3b remains open.** Resumes
[cache invalidation](contact-invalidation.md) at local suite commit
`26d921ffd748483e89884f08a6af126ebfd331f0`, on the clean registered
`feature/2d-suite` worktree descended from reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`. No setup was needed.

## Implemented scope

`PhysicsBackendWorld.ProbeTrackedContacts` gathers the complete geometric
endpoint set involving facade-tracked rigid bodies before replacing its output.
Any failed probe/count mismatch preserves the caller's previous output. Calls
run on the main thread between solves, without structural mutations. Reciprocal
probes intentionally retain both reports; the reconciler deduplicates them.

`PhysicsRigidContacts` owns one internal pair history for one borrowed backend
world. It combines the existing ordered rigid event stream with final geometry,
using existing `PhysicsContactEvent` payloads and an explicit `hasEndpoint` flag.
Pair keys include canonical full-generation body IDs, full 64-bit object IDs
and sensor status. Canonicalization swaps object identities and reverses the
normal. The first endpoint report supplies the point (on that probe's source
surface), normal and speed; there is no reconstructed solver impulse or CCD
time-of-impact manifold. Exit records always have absent geometry, including
an Exit followed by reentry with a new endpoint in the same tick.

Boundary policy is explicit: a pair present in both the previous published
endpoint set and the final endpoint set emits one Stay. This suppresses raw
Jolt sleep/cache eviction and rebuild artifacts. For other pairs the reducer
retains ordered starts/stops, ignores duplicate transitions, then adds missing
endpoint Enter/Exit records in canonical order. Transient CCD Enter/Exit can
survive even with no final overlap. Repeated/out-of-order tick IDs, failed
reads and events involving neither a tracked body nor a historical pair refuse
publication, preserving the previous tick and records. Typed errors distinguish
invalid ticks, failed reads and untracked pairs. A failed tick can be retried.

Enable the provider stream before the first solve. Call Capture once after a
successful solve and the final follower movement, before structural changes.
The caller must Clear the reducer after backend Clear/restore/rebuild, and
drop it before disposing the borrowed world. Clear drops history without
inventing Exit records. Capturing neither steps nor activates bodies, changes
motion/pose/velocity, invalidates caches, consumes legacy events nor dispatches
gameplay callbacks. The coordinator must perform cache invalidation separately.

This is **geometric reconciliation, not complete Jolt follower refresh**:

- Endpoint probes still bypass listener validation and material overrides.
  Do not install this as a replacement for gameplay dispatch until that policy
  is implemented and tested. A rejected solver pair could still geometrically
  overlap; this checkpoint does not claim to solve that difference.
- The raw stream cannot distinguish genuine intra-tick separation/recontact
  from cache churn for a boundary-persistent pair. Such a pair emits Stay.
  Richer provenance is needed before promising exact repeated recontact events
  for it. Transient pairs absent at either boundary retain ordered transitions.
- Purely native, untracked rigid pairs (for example two ragdoll bodies) do not
  have a complete endpoint snapshot here. Their events reject Capture instead
  of manufacturing transients. An event involving a tracked peer is covered.
  Creating and destroying both endpoints of a new transient pair before capture
  also falls outside the required stable-membership interval.
- Sleeping-peer activation, listener semantics, complete native-only tracking,
  Rapier3D endpoint support and failed-refresh integration remain unfinished.
  There is no performance/determinism claim for scanning every tracked body.

No Scene call site, new ECS authoring components, Transform writes, persisted
fields/schema, managed API or D3c dispatch. Existing common event payloads and
provider/pair-reduction patterns are reused. Full build regenerated 731 bindings
at ABI `7d53a43cda9c2060`, with no tracked generated API changes.

## Executed checks

Linux x64 Debug/JIT only. Commands run from suite root unless stated otherwise.
Raw log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean intended checkpoint, branch, registration and ancestry verified |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Initial diagnostic](rigid-reconciliation/initial-build.txt), then [successful build](rigid-reconciliation/launcher-build.txt) and [extended-fixture build](rigid-reconciliation/launcher-build-extended.txt) |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full native/Beef/managed/language-service build and binding regeneration](rigid-reconciliation/engine-build.txt) PASS |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](rigid-reconciliation/scene-test.txt) PASS, including prior D3b/D3a tests; deliberate Missing2D diagnostic expected |
| Same launcher/project with `--headless --frames 9000` | [Unchanged D1 Jolt baseline](rigid-reconciliation/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](rigid-reconciliation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](rigid-reconciliation/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-rigid-reconciliation-l_sbdo4h/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](rigid-reconciliation/export-packed.txt) PASS; [output destination](rigid-reconciliation/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](rigid-reconciliation/packed-scene-test.txt) PASS |
| In export, `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](rigid-reconciliation/packed-baseline.txt) PASS |
| Explicit runtime PASS-marker/no-FAIL/no-exception assertions; full source/staged review; `git diff --check`; `git diff --cached --check`; local Markdown links; every tracked baseline fixture byte; source fingerprint and baseline ancestry | PASS |

The focused host gate covers duplicate/reciprocal endpoints, canonical IDs and
normals, absent Exit/CCD geometry, boundary-persistent cache churn, two swept
crossings, new-pair intra-tick reentry, solid/trigger identity changes, changed
64-bit object IDs, 160-pair fallback ordering, repeated ticks, Clear and invalid
provider reads. Real Jolt worlds cover sleep-driven cache removal over 180
steps, wake/rebuild Stay, post-solve follower departure/arrival without another
integration, physical filter exclusion/restoration, destruction/generation
reuse, legacy collection on and off, and independent live worlds with aliasing
local IDs. A real 600 m/s CCD bounce retains Enter and Exit and ends separated.
A test-only Jolt subclass injects failed probes, changed probe/stream counts
and an untracked event to exercise transactional publication and retry. No
runtime fixture failures occurred.

The first compiler attempt used Span constructor syntax for test expectation
lists and omitted parentheses around a Beef ternary condition. One targeted
fix changed the test expectation representation and parenthesized the condition;
all subsequent builds passed. Existing unrelated compiler warnings remain.
No native/provider code changed, so native sanitizer suites were not repeated.

## Exact remaining work

1. Finish follower refresh semantics before installing this reducer: listener
   validation/material behavior, activation of sleeping peers, complete native
   body tracking, provenance for boundary-persistent recontact if required,
   Rapier3D support or explicit mixed-owner rejection, and reporting/recovery
   when refresh fails. Apply cache invalidation after final follower changes;
   never integrate again. Add actual coordinator call sites and dispatch only
   after the shared pose is committed.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime lifecycle
   on ordinary GameObjects beside existing 3D components: registration,
   enabled/structural handling, validation, authored body/object mapping and
   project layers. Current tests still create planar bodies at the provider seam.
3. Implement D2's scene/prefab schema/migration gate before persisting shared
   Transform owner policy. Add prepare/capture/solve/readback/follower-refresh/
   single-commit coordination to Scene; retain authority on backend failure,
   acknowledge committed Transform versions, queue post-capture edits and reset
   interpolation/rollback state on owner/effective-motion changes.
4. Apply effective follower types and targets every tick. Test actual same-
   GameObject dual bodies under both owners: velocity-retaining teleports,
   parenting/reparenting, moving ancestors, singular/sheared parents, off-plane
   pose preservation, and follower joint limitations. Existing pose math tests
   are not dual-body coordinator conformance.
5. Map final 2D contacts to authored GameObjects and capture after follower
   refresh. Complete common-pattern managed authoring/action/query APIs in
   public degrees, diagnostics and debug draw; regenerate bindings. Verify
   scene/prefab/project persistence, references/migration/reload, feature-by-
   feature authored conformance, independent mixed worlds and standalone
   delivery. D3c callbacks remain separate.

No full D3b conformance, component persistence, interactive editor, loose export,
NativeAOT, replay/networking, combined real Rapier3D runtime or non-Linux pass
is claimed. Full supported build/execution matrix remains at D13a. D3b stays
unchecked; no other checklist item started.

Removed only the launcher's generated local engine-path line. Every tracked
baseline fixture byte equals HEAD. Source dirty-dev tracked binary-diff SHA-256
remains `6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Source/compiler/Rapier worktrees remain intact. The Desktop roadmap records
the local checkpoint commit, commands and outcomes; resume this remaining-work
list without repeating the completed primitive checkpoints.

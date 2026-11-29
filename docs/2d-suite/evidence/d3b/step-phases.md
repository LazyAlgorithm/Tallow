# D3b checkpoint — split 3D facade step phases

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`0e3832e5ab56e83ffecd49423e33f6376d6a5220`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and prior
checkpoints. No setup or source-worktree changes needed.

**D3b remains incomplete and unchecked.** This implements the 3D facade phase
separation prerequisite from the [previous checkpoint](planar-motion.md), not
the shared pose coordinator or post-solve follower refresh. Scene still calls
ordinary `PhysicsWorld.Step` and independently steps the planar world. There
are no new authored components, persisted owner setting, managed APIs or D3c
callbacks.

## Implementation and host coverage

`PhysicsWorld.Step` composes internal preparation, solve and legacy publication.
Preparation retains existing gameplay/network Transform synchronization,
kinematic targets, soft-body/rope preparation, proxy updates and gravity. Solve
starts contact recording and integrates once, preserving timing/capacity error
reporting. `TryReadStepState` reads a tracked, in-world solver candidate directly,
without `GetState`'s Transform flush. It neither publishes nor integrates.
`CompleteStep(false)` ends readback without publication or acknowledging
Transform versions; `true` calls the existing moving-body publication loop.

An internal Idle/Prepared/Solved guard rejects repeated/out-of-order operations;
invalid intervals cannot replace a pending tick. Clear releases pending phases
and destroys their bodies. Exact restore rejects pending ticks and works again
after completion. No managed bindings expose the internal phases.

The real Jolt facade gate covers:

- Solve leaves Transform/version untouched; repeated solve cannot double
  integrate; repeated readback cannot flush a later external Transform edit.
- Completion without publication preserves the external edit for the next
  preparation, which teleports once and retains velocity. Ordinary publication
  invokes the existing two-channel Transform setter once and preserves scale.
- Invalid intervals, unknown IDs, wrong phase, duplicate publication, snapshot
  restore rejection during prepared/solved phases, and Clear/reuse at both phases.
- Two 120-tick comparisons of ordinary Step versus explicit phases, for dynamic
  and kinematic bodies under a uniformly scaled, tilted parent: teleport,
  parent movement, preserve-world unparenting and local-preserving reparenting.
  Positions/rotation axes/scales use 1e-5 tolerance; dynamic velocities use 1e-5,
  derived kinematic velocities 1e-3 (parent inverse roundoff amplified by 1/dt).
- Separate 240-tick unparented, rotation-frozen falling/resting boxes compare
  poses, velocities and actual floor contact counts/kinds/normals/points through
  sleep. The independent D1 fixture also verifies existing trigger dispatch.

These are facade tests, **not** same-GameObject dual-body, shared-owner,
singular/sheared-parent, post-capture edit queuing or off-plane owner conformance.
Readback is a live provider read, not an immutable snapshot. Internal callers
must avoid structural/body mutations between phases. The future coordinator
must capture candidates before changing followers, acknowledge its own commit,
handle failed steps, invalidate interpolation/rollback history, queue late edits
and implement provider contact refresh. The phase guards alone do not do those
jobs. `CompleteStep(false)` does not undo preparation/integration, and legacy
GetState/SaveExact can still flush Transform changes if called between phases.

## Commands and results

Final commands returned 0. Raw logs have trailing whitespace normalized.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean registered worktree and baseline ancestry PASS |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | Initial test-local short-circuit variable scope [compile failure](step-phases/initial-build.txt); corrected declaration, subsequent direct builds passed; [final direct build](step-phases/beef-build.txt) includes explicit snapshot and sleep assertions |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full host build](step-phases/engine-build.txt) PASS; native/Beef/managed/language service, 731 regenerated bindings at ABI `7d53a43cda9c2060`, no tracked generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](step-phases/scene-test.txt) PASS, including phase tests and prior D3b/D3a gates; Missing2D diagnostic intentional |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](step-phases/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](step-phases/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](step-phases/exporter-build.txt) PASS; selected SDK by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-step-phases-yya_ndie/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](step-phases/export-packed.txt) PASS; [replacement](step-phases/export-packed-final.txt) with `--replace` after final snapshot/sleep assertions and player rebuild, limited to this session's output |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](step-phases/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](step-phases/packed-baseline.txt) PASS |
| Source/staged diff review and whitespace checks, local Markdown links, full baseline fixture byte comparison | PASS |

Test development exposed incorrect exact-version/scale assertions (the existing
setter increments version for each channel), parent-inverse rounding in derived
kinematic velocities, and accumulating impact differences when combining long
box contacts with that hierarchy fixture. [Intermediate diagnostics](step-phases/initial-test-diagnostics.txt)
retain failed assertions and measured velocity differences around 1e-5.
Separated contact equivalence from the hierarchy fixture rather than making
contact/pose comparisons broadly tolerant. Extended the floor fixture to reach
actual contact. No provider/solver fixes or changes to Transform were needed.

## Exact remaining work

1. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime lifecycle,
   registration, enable/disable/structural handling, authored body/object mapping,
   shape validation and project-layer integration on mixed GameObjects.
2. Persist shared Transform ownership with D2 scene/prefab schema/migration gates.
   Implement proven Jolt post-solve follower contact/query refresh without another
   integration (Step(0) skips collision detection in pinned Jolt). Integrate these
   phases, prior owner/math and effective-motion primitives into Scene's one
   scheduled pose commit; backend failure must not transfer authority. Replace
   the legacy publication loop for coordinated bodies and acknowledge versions.
3. Apply tick-boundary ownership/effective-type transitions and follower targets
   every tick; reset interpolation and rollback history, retain teleport velocity,
   validate parents and queue post-capture edits. Test real same-GameObject dual
   bodies under both owners, teleports, parenting/reparenting, moving ancestors,
   singular/sheared parents and preservation of off-plane pose.
4. Capture ECS contacts after the last follower refresh, map body IDs to authored
   objects, add managed component/action/query APIs using common patterns and
   public degree conversion, regenerate bindings, and add diagnostics/debug draw.
   D3c gameplay callback dispatch remains a separate item.
5. Test body/joint/owner/reference scene/prefab/project persistence, reload,
   migration/error paths, every authored D3b feature, mixed-world dimension-local
   contacts/queries, and standalone authored-component conformance.

Only Linux x64 Debug/JIT packed runtime coverage here. Normal engine/player use
Jolt + Rapier2D + Rapier3D stub; real Rapier3D facade tests explicitly skip.
No interactive editor, loose export, NativeAOT, networking/replay, combined
Rapier3D engine or non-Linux claim. No native provider changes: native sanitizer
suites were not repeated for this Beef facade change. Full supported matrix
remains pending at D13a. No other checklist item started.

Removed only the launcher's generated engine-path line; every tracked baseline
fixture byte matches HEAD. Source dev remains dirty `dev`, ahead 4 at the reviewed
pin, tracked binary-diff SHA-256
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d` unchanged.
Source/compiler/Rapier worktrees were not written. The Desktop roadmap records
the local checkpoint commit ID.

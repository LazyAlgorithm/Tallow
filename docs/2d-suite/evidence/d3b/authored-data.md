# D3b checkpoint: authored planar ECS configuration

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `87d69d724094050e3429b37c3418b54246d9102a`, with reviewed-pin
ancestry verified. Read the Desktop roadmap, source AGENTS.md, suite
ARCHITECTURE.md, accepted D2 contract, [contact validation](contact-validation.md)
and [persistence prerequisites](source-changes.md). Source worktrees unchanged.

## Change and boundary

Configuration-only `Rigidbody2D`, `Collider2D` and `Joint2D` handles now use the
existing ComponentHandle/HandleData registry, field reflection, enabled state,
queries, object references and scene/prefab persistence. Each stores distinct
planar data on the GameObject's original entity beside any 3D components.
There are no proxy GameObjects or dimension tags. Shared PhysicsMotion and
PhysicsMaterialCombine enums are reused. Provider enums now retain reflection
metadata for ordinary enum field editing and serialization.

Body settings cover motion, mass, signed gravity scale, damping, sleep, CCD and
rotation lock. The primitive collider covers box/circle/capsule geometry, offset,
trigger, full-width membership/mask and material coefficients/combine rules.
The joint covers typed connected-body references, kind, independent anchors,
fixed frame angles, slider axes, length/spring settings, collision policy,
limits and motors. Authored angular fields use degrees; conversion and runtime
application remain for the synchronizer. Polygon/chain/compound authoring is
absent. Collider2D is currently one primitive per object.

Side-effect-free typed validation rejects unsupported revisions, invalid enums,
nonfinite/invalid geometry and settings, and unsupported motor/limit kinds.
Inactive shape fields and dormant controls are validated too, so later kind
changes cannot activate invalid retained inputs. Values are retained for repair,
not clamped. Missing providers retain typed fields and disabled state. A hidden
per-component schemaVersion defaults to 1; unsupported revisions stay inspectable
and return UnsupportedSchema. This is **not** transactional load refusal,
unknown-field preservation, ordered migration or project revision activation.
Those prerequisites remain open; no forward/backward editing guarantee is made.

Valid handles explicitly return SynchronizationPending from SimulationStatus.
These are saved settings, not simulated authored components yet. No bodies or
joints are created, no Transform writes or successful force/velocity actions are
exposed, and no C# component API or D3c dispatch is added. The provider and Scene
step order are unchanged. Do not treat this checkpoint as the completed physics
surface or project persistence of working authored simulations.

## Verification

Linux x64 Debug/JIT. Raw evidence: [authored-data/](authored-data/).

Tests exercise real shared ECS storage/queries, both body data types on one entity,
all nondefault fields through canonical scene save/load, unsigned high filter
bits, enabled state, actual prefab file save/instantiate and internal reference
remapping, removed handles, destroyed target lookup, missing-provider round trip,
unsupported revisions and invalid value preservation. SimulationPending is
checked with no backend mapping or pose write. Existing provider and contact
conformance remains active.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended branch, registration and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](authored-data/engine-build.txt) PASS; 731 bindings regenerated, ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](authored-data/scene-test.txt) PASS, authored-data and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [Baseline](authored-data/baseline-headless.txt) PASS |
| After full generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](authored-data/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](authored-data/exporter-build.txt) PASS |
| Engine SDK exporter with isolated tracked-baseline copy, fresh packed Linux Debug/JIT export | [Export](authored-data/export-packed.txt) PASS; [exact command](authored-data/export-command.txt), [output](authored-data/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](authored-data/packed-scene-test.txt) and [baseline](authored-data/packed-baseline.txt) PASS |
| Prior corresponding gates, baseline/source preservation, whitespace, ancestry and roadmap invariants | [Verification](authored-data/verification.txt) PASS |

Initial build errors (explicit struct field initialization, qualified static
lookup, and use of Query<A,B> rather than single-type EntitiesWith) were corrected;
[initial log](authored-data/build-initial.txt) retained. Existing unrelated
warnings/expected refusal diagnostics remain. Native code unchanged; sanitizer
suites not repeated. Actual Rapier3D gates SKIP (archive not linked). Interactive
Inspector, managed authoring, NativeAOT, networking/replay, new loose export,
working authored simulation persistence and non-Linux execution remain unverified.
The full supported matrix stays D13a.

## Exact remaining work

1. Resume [source-changes.md](source-changes.md#exact-remaining-work) whole-world
   immutable staging/publication/rollback/crash recovery/cleanup and external
   writer races; asset completion, immediate preview invalidation/offline
   reassignment/global orphan handling; revision activation, transactional project
   metadata, selected-engine compatibility and ordered/idempotent migrations.
2. Wire these authored settings into dedicated runtime ECS state and shared
   lifecycle/scheduling, validated geometry and live settings/actions. Handle
   invalid/missing providers, enable/disable/removal, recovery, owned teardown
   with full assignment references, compounds/per-collider identity/material/mass
   and removal-before-first-contact-capture history. Implement joint creation,
   independent frames/axes, degrees conversion and follower diagnostics. Replace
   SynchronizationPending only when actual synchronization is installed.
3. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action policy. Use facade
   SetStepMotion/history invalidation/exact commit acknowledgement; capture
   Contacts2D after final refresh then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains.
4. Managed component/query APIs, generated bindings and complete authored-feature
   and both-body teleport/parent/off-plane/owner-transition/follower-joint/debug/
   error host/player conformance, working project persistence and CCD limits.

Do not repeat completed configuration storage/reflection/reference round trips or
prior contact validation/assignment/reference, facade, geometry/query and
live-control work. Full binding generation precedes Player compilation. D3b
stays unchecked with identical wording. No other item started. Commit ID is in
the Desktop roadmap.

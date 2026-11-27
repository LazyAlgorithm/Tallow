# D3b checkpoint: contacts whose bodies are destroyed before capture

Verified portion, 2026-11-27. **D3b remains open.** Resumes the
[follower activation checkpoint](follower-wake.md) at local commit
`e47f580694e42fd8f3e68039f9165e9d0f6312c0` on clean registered
`feature/2d-suite`, with reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified. Read the
Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, D2 contract and
prior checkpoint. No setup needed; source worktrees remain intact.

## Change

A new contact can begin and lose both bodies before the scene captures its
final endpoint snapshot. The previous reducer rejected that capture when the
pair had neither a surviving body nor previously published history. This also
blocked unrelated pair publication in that world.

The existing Jolt listener stream already copies full-generation body IDs,
64-bit object IDs and sensor classification at contact time, retaining these
for removal events. Those records are self-contained lifecycle provenance.
The provider contract now states this explicitly. Current broad-phase
membership cannot validate historical events: removed bodies are legitimate,
and a single live numeric body ID could never authenticate a whole event.
Providers are trusted to supply records from their own world, as with other
provider outputs; the reducer does not authenticate a malicious provider.

`PhysicsRigidContacts.Capture` now validates distinct nonsentinel body IDs and
0/1 started/sensor fields, returning `InvalidEvent` transactionally for malformed
data. It accepts valid historical transitions regardless of current membership.
Existing ordered reduction emits the transient Enter then Exit, without
inventing an endpoint manifold. Final geometry still supplies live pairs and
closes outstanding starts. Capture excludes structural mutation during its
reads, but no longer requires both bodies to survive between solve and capture.
No new integration, wake, cache invalidation or gameplay dispatch occurs.

No native implementation or ABI layout changed. No authored ECS component,
Scene coordinator, Transform writer/schema, managed API or D3c callback added.
The listener/material and boundary-persistent recontact policies remain open.

## Verification

Linux x64 Debug/JIT packed only. Commands run from the suite root unless stated.
Raw log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -4 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registered branch and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` (initial and final) | [Initial build](destroyed-transient/engine-build.txt) and [final full build](destroyed-transient/engine-build-final.txt) PASS; 731 bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](destroyed-transient/scene-test.txt) PASS, new destroyed-transient and all prior D3b/D3a gates |
| Same launcher/project with `--headless --frames 9000` | [Original D1 baseline](destroyed-transient/baseline-headless.txt) PASS; y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation, `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](destroyed-transient/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](destroyed-transient/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-destroyed-transient-97gsc2aj/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](destroyed-transient/export-packed.txt) PASS; [destination](destroyed-transient/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](destroyed-transient/packed-scene-test.txt) PASS |
| In export, `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](destroyed-transient/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions; source/staged diff/whitespace review; Markdown links; every tracked baseline fixture byte; source fingerprint/ancestry | PASS; [verification](destroyed-transient/verification.txt) |

Initial and final full builds passed. Review corrected the replacement-identity
expectation to account for canonical body order after slot reuse before runtime
testing. No compiler/runtime fixes were required. Native sanitizer suites were
not repeated for Beef-only behavior changes and native header comments. Expected
Missing2D diagnostics and existing build warnings remain; Rapier3D runtime gates
explicitly SKIP because its archive is absent.

The real-Jolt regressions create a new trigger pair, solve once, destroy both
bodies before the first Capture, and verify exactly one Enter/Exit with original
full identities and absent geometry. Variants cover facade/native-only bodies
and legacy contact collection on/off. An independent live world stays empty.
Fresh generations reuse freed slots; deferred removals do not close replacement
pairs or duplicate exits. Replacement Enter/Stay, repeated-tick rejection and
Clear/reuse pass. Existing actual CCD, sleeping contacts and follower wake gates
also run. Injected invalid body sentinel, self-pair and nonboolean classification
fields preserve prior tick, pairs and records, followed by successful retry.

## Exact remaining work

1. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and lifecycle on
   ordinary GameObjects beside 3D components: registration, enabled/structural
   handling, validation, body/object mapping, layers and managed component/query
   patterns. Current planar fixtures still create bodies at the provider seam.
2. Implement the D2 scene/prefab schema/migration gates before persisting
   Transform owner policy. Install Scene prepare/capture/solve/readback/final
   follower refresh/single-commit coordination, preserving authority on backend
   failure, acknowledging committed Transform versions and queuing late edits.
   Reset interpolation/rollback on owner/effective-motion changes.
3. Finish contact publication policy: listener validation/material overrides,
   boundary-persistent recontact provenance if required, Rapier3D support or
   explicit mixed-owner rejection, and transactional provider-failure recovery.
   The destroyed-transient membership gap is fixed; live activation still must
   retain current body membership. Capture old/new follower endpoint snapshots,
   wake their nonsensor union and invalidate follower caches after final movement
   without a second solve. All-rigid scans have no performance guarantee.
4. Apply effective follower types/targets each tick; test actual same-GameObject
   dual bodies under both owners, velocity-retaining teleports, parenting,
   moving ancestors, singular/sheared parents, off-plane preservation and joint
   limitations. Current adapter/math gates are not coordinator conformance.
5. Map final planar contacts to authored GameObjects after refresh. Complete
   common-pattern managed actions/queries in public degrees, diagnostics and
   debug draw; regenerate bindings. Verify scene/prefab/project persistence,
   migration/reload, every authored feature, mixed worlds and standalone delivery.
   D3c callback dispatch remains separate.

Scene still solves worlds separately; TransformData has no owner policy.
No full authored D3b conformance, component persistence, interactive editor,
loose export, NativeAOT, replay/networking, combined real Rapier3D engine or
non-Linux pass is claimed. Full supported build/execution matrix remains at
D13a. D3b stays unchecked; no other checklist item started.

# D3b checkpoint: Jolt follower contact cache invalidation

Verified implementation portion, 2026-11-27. **D3b remains open.** Resumes
[ordered solver stream](contact-stream.md) at suite commit
`fc07d3ee4dc3741b8858dd60233ad506b6b019bd`, on the clean registered
`feature/2d-suite` worktree descended from reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`. No setup or source-worktree writes.

## Implemented scope

Optional internal `PhysicsBackendWorld.InvalidateBodyContacts` marks a tracked
Jolt rigid body's contact cache invalid for the next active solve. It uses the
pinned JoltC `JPH_BodyInterface_InvalidateContactCache` export directly, avoiding
a redundant native wrapper. The Beef adapter rejects untracked, destroyed and
stale-generation IDs, including after Clear. Other providers return unsupported.
Only call between updates on the main thread, excluding structural mutations.

Invalidation does not integrate, wake bodies, change pose/velocity, invoke
listeners, consume pending events or reconcile gameplay contacts. Repeating it
is idempotent. This is separate from endpoint geometry and ordered solver
transitions: it prevents a subsequent solve from reusing pre-refresh cached
manifolds. A small post-solve pose change alone does not set Jolt's invalid flag.
The future coordinator must request invalidation after applying follower poses.
No Scene call site has been installed by this checkpoint.

With every body asleep Jolt skips the solve and retains the invalid flag until
an active update. The coordinator still needs an explicit activation policy for
new follower overlaps with sleeping peers; invalidation alone does not supply
that policy. It also must not translate cache rebuild callbacks directly into
gameplay exits/enters. Endpoint probes still bypass listener validation, while
the next actual solve runs validation again. Listener eligibility/material
semantics for follower contact refresh remain unresolved.

No authored components, shared Transform writes, persistence/schema changes,
C# gameplay API or D3c dispatch. Binding generation remains 731 bindings at ABI
`7d53a43cda9c2060`, with no tracked generated API changes.

## Executed checks

Linux x64 only. Commands run from suite root unless stated otherwise; logs have
trailing whitespace normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | Clean intended branch/checkpoint and baseline ancestry passed |
| `python3 tools/test_physics_contact_stream.py` | [GCC warnings-as-errors](contact-invalidation/native-gcc.txt) PASS |
| Same with `--sanitize` | [Clang ASan/UBSan/leak detection](contact-invalidation/native-sanitize.txt) PASS; Jolt/JoltC archives uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build and binding regeneration](contact-invalidation/engine-build.txt) PASS |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gate](contact-invalidation/scene-test.txt) PASS including prior D3b and D3a gates; deliberate Missing2D diagnostic expected |
| Same launcher/project with `--headless --frames 9000` | [D1 Jolt baseline](contact-invalidation/baseline-headless.txt) PASS: y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final launcher build](contact-invalidation/launcher-build-final.txt) PASS after correcting the existing probe fixture |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Initial Player build](contact-invalidation/player-build.txt) and [final Player build](contact-invalidation/player-build-final.txt) PASS, after full binding generation completed |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-invalidation/exporter-build.txt) PASS; SDK selected by importing existing `tools/dotnet_sdk.py` |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Initial packed export](contact-invalidation/export-packed.txt) and [final replacement](contact-invalidation/export-packed-final.txt) PASS; [temporary destination](contact-invalidation/export-output.txt) |
| In export, `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gates](contact-invalidation/packed-scene-test.txt) PASS |
| In export, `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](contact-invalidation/packed-baseline.txt) PASS |
| Source/staged diff review, `git diff --check`, `git diff --cached --check`, local Markdown links, tracked baseline fixture bytes and source fingerprint | PASS |

The native fixture observes a real pair's validation callback: the second solve
reuses its contact cache without validation; explicit invalidation forces the
next solve to validate and reject the pair, retaining Exit in the ordered
stream. Geometric probes still show the overlap. Reallowing validation produces
a subsequent Enter. Covers below-threshold follower movement, repeated calls,
unchanged position/linear velocity/activity/event buffer, independent live
worlds with aliasing IDs, fully sleeping updates and later activation, and
removal/reuse while the invalid-body list is populated. Existing stream tests
still cover transient CCD and compound contacts. The new fixture tests one
contact pair; no general concurrency or determinism claim.

The real Beef/engine gate exercises the composed listener with legacy contact
collection both enabled and disabled. Confirms pending Enter survives calls,
legacy Stay survives a cache rebuild, a moved follower immediately loses its
endpoint overlap without another integration, the next solve removes the stale
pair, sleep remains unchanged, and invalid/destroyed/reused/Clear handles are
rejected with clean world reuse. No runtime/provider fixes were required.

An initial native assertion expected all-sleeping Update to clear the invalid
flag. Inspection of pinned PhysicsSystem::Update's no-active-body early return
explained the failure; corrected the assertion and documented the actual
behavior. [Initial diagnostic](contact-invalidation/initial-sleep-assertion.txt).
No compiler fixes or sanitizer failures.

The first packed run passed the new invalidation gate but failed the earlier
probe gate. Its fixture used group masks 1 and 2 with `separateWorldStates = 1`,
which allocates only groups 0 and 1 (`1 << bits`). Thus group 2 indexed outside
the configured Jolt filter table; launcher success was not valid evidence for
that fixture. Corrected the fixture to two bits, allocating groups 0 through 3.
[Initial packed failure](contact-invalidation/initial-packed-probe-failure.txt)
is retained. Rebuilt launcher and Player sequentially, reran both host gates,
replaced only this session's temporary export with `--replace`, and reran both
packed gates. Final logs are linked above.

## Exact remaining work

1. Implement complete Jolt follower contact reconciliation using ordered solver
   transitions plus current endpoint probes: preserve transient CCD pairs,
   replace stale endpoints, suppress cache-rebuild/sleep artifacts, handle
   physical filter/sensor/compound/removal changes, and define listener
   validation/material behavior and failed-refresh handling. Use this cache
   invalidation primitive after follower changes; separately define and test
   activation of affected sleeping bodies. Supply equivalent Rapier3D support
   or explicitly reject unsupported mixed ownership.
2. Dedicated ECS Rigidbody2D/Collider2D/joint configuration and runtime lifecycle:
   registration, enabled/structural handling, authored object mapping,
   validation and project-layer integration beside existing 3D components.
3. Persist shared Transform ownership with D2 schema/migration rules; integrate
   prepare/solve/readback, owner math and effective motion into Scene's single
   commit. Resolve authority at tick start without failure fallback; acknowledge
   committed versions, queue post-capture edits, reset history/interpolation on
   transitions, and validate parent inverses.
4. Apply follower targets/types each tick and test actual same-GameObject bodies
   under both owners: velocity-retaining teleports, parenting/reparenting,
   moving ancestors, singular/sheared parents, off-plane pose and follower joint
   limitations. These remain absent, not inferred from primitive tests.
5. Capture contacts after final refresh and map backend IDs to authored objects;
   provide common-pattern managed component/action/query APIs in public degrees,
   diagnostics and debug draw; regenerate bindings. Verify scene/prefab/project
   persistence, references/migration/reload, authored feature conformance,
   independent mixed worlds and standalone exports. D3c callbacks stay separate.

Coverage is Linux x64 Debug/JIT packed. No full D3b conformance, interactive
editor, loose export, NativeAOT, replay/networking, combined real Rapier3D
engine runtime or non-Linux claims. Full supported matrix stays at D13a.
D3b remains unchecked; no other item started.

Removed only the launcher's generated local engine-path line. Every tracked
baseline fixture byte equals HEAD. Source dirty-dev tracked binary-diff SHA-256
remains `6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`;
source/compiler/Rapier worktrees intact. The Desktop roadmap records the local
checkpoint commit and commands; resume from the remaining work above.

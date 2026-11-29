# D3b checkpoint: ECS contact state

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`f1526695486c0122a79cb32bc2efb5a50624afda`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source `tallow-dev/AGENTS.md`, suite `ARCHITECTURE.md`, D2 contract and
previous D3b evidence. Verified branch, registration and ancestry with
`git status --short --branch`, `git rev-parse HEAD`,
`git worktree list --porcelain` and `git merge-base --is-ancestor`.
No setup was needed. No other checklist item was started.

**D3b remains incomplete.** This implements the contact reconciliation
prerequisite, without Rigidbody2D/Collider2D/joint authoring, shared pose
ownership, managed component/query APIs or component persistence. The
[remaining gates](execution.md#remaining-blockers-to-completing-d3b) still apply.
The local checkpoint commit ID is recorded in the Desktop roadmap.

## Implementation and executed assertions

`Engine/src/Physics/PhysicsContacts2D.bf` adds transient
`PhysicsContactPair2D` and `PhysicsContactTransition2D` data to the scene's
existing Flecs world. There is no second ECS world or shared-component fork.
The scene-owned collector keeps pair identities, publishes pair state and
ordered transitions, and deletes them before the provider or ECS world goes.
These runtime-only structs have no authoring `[Component]` attribute and do
not serialize native body IDs. Gameplay callbacks are still D3c work.

Capture runs once after a successful `Tick.Physics` solve. The future shared
pose coordinator must keep capture **after its final follower refresh**, before
contact dispatch; the current scene still has no shared-pose orchestration.
The standalone refresh test already exercises this required placement.
Calling Capture repeatedly on one provider tick is unsupported: the provider's
event stream is nonconsuming. Query iteration order is not transition order;
consumers use transition `sequence` (or `TransitionAt`), within `tick`.

| Assertion | Observed result |
|---|---|
| Current pair storage | Flecs queries see one pair entity per canonical body pair and sensor/solid kind; identity survives Stay, expires on Exit |
| Ordered transitions | Provider ordering retained, including Enter/Exit/Enter/Exit in one tick; duplicate start/stop ignored; removed endpoint flag retained |
| Endpoint reconciliation | Multiple manifold records yield one pair and summed reported impulses; first geometry retained with canonical normal orientation; persistent pairs emit one Stay |
| Missing events | Endpoint-only pairs synthesize Enter/Stay/Exit; sorted body IDs/kind make fallback ordering deterministic; 128 pairs tested |
| Swept contacts | Actual 400 m/s CCD sensor crossing yields ECS Enter then Exit, no active endpoint pair and no fabricated geometry |
| Post-solve refresh | Solve-produced overlap removed by follower pose refresh retains Enter/Exit; two refreshes produce no duplicates; no second integration |
| Teardown | Removed touching body emits one Exit with historical ID; StopPlay, restart and Clear while playing release transient entities; ten scene destructors run with active contact pairs |
| Isolation and persistence boundary | Separate scene world has no peer's contacts; saved scene omits transient contact entities; 3D baseline unchanged |
| Error boundary | Null capture returns false and preserves the published tick; code reads/sizes both provider buffers before replacing publication, reports failed capture in Scene |

`hasEndpoint` explicitly distinguishes final-snapshot geometry from event-only
pairs. It does not claim a time-of-impact manifold. Active pair entities last
until Exit; transition entities last one successful capture. Failed capture
retains previous publication; future dispatch must not interpret it as a fresh
tick. Stop/unload clears state without synthesizing gameplay exits.

## Commands and results

Commands run from the suite root. Final commands returned exit 0. Provider
archive/toolchains unchanged from D3a; no native source changes or new platform
support. Logs have only trailing whitespace normalized for repository checks.

| Command | Evidence |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](contact-state/engine-build.txt): native, Beef, reflected manifest, 731 regenerated bindings (ABI `7d53a43cda9c2060`), relink, managed runtime and language service pass. No tracked generated API diff. Existing SDK/Beef/.NET warnings remain. |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final Beef build](contact-state/beef-build.txt), including final Clear/destructor test additions |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](contact-state/scene-test.txt): `D3b contact-state RESULT PASS`, existing provider/event ABI gates and `D3a RESULT PASS`; intentional missing-provider diagnostic |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](contact-state/baseline-headless.txt): y=0.4800, trigger enter/exit, Ground contact, ray/hierarchy, Start once and Destroy PASS |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](contact-state/player-build.txt) pass |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-state/exporter-build.txt) pass; SDK selected through existing `tools/dotnet_sdk.py` |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-contacts-1ajgti44/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Initial packed export](contact-state/export-packed.txt) pass |
| Same export with `--replace`, after final test additions/player rebuild | [Final packed export](contact-state/export-packed-final.txt) pass; replaced only this session's temporary package |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed contact and scene gates](contact-state/packed-scene-test.txt) pass |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](contact-state/packed-baseline.txt) pass |
| `git diff --check`; staged review; local Markdown link checks; baseline ancestry | Pass |

Compiler diagnostics during development: Vector2 has no unary minus; scalar
UInt32/Boolean have no CompareTo methods. Replaced these with the existing
vector multiply and explicit comparisons. Test ternary enum inference required
an explicit enum type; list sensor initialization required int32 conversion.
Each diagnosed directly within the repository's fix limit. No runtime test
failure or solver workaround was needed.

## Open gates and source preservation

No complete D3b PASS is claimed. Body/collider/joint ECS authoring and runtime
lifecycle, shared Transform owner/single commit/effective followers, same-object
teleports/parenting/off-plane pose tests, managed APIs, component schema and
scene/prefab/project persistence, body-to-GameObject contact mapping, editor
debug drawing and full feature-by-feature host conformance remain unfinished.
No network replay, interactive editor, NativeAOT, loose export, combined
Rapier3D runtime or non-Linux run. D13a's full supported build/runtime matrix
remains pending and no other checklist item was started.

Source `tallow-dev` remains dirty `dev`, ahead 4 at the reviewed pin;
`git -C /home/zerker24/GitWorktrees/tallow-dev diff --binary | sha256sum`
remains `6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Rapier source still has its same four dirty binding files and `tallow-wip/`.
Compiler source has its pre-existing dirty files; no source worktree was edited.
Removed only launcher's generated `engine` line from the baseline project;
all baseline fixture bytes match HEAD. Suite changes are committed locally.
The Desktop checklist line stays unchanged and unchecked.

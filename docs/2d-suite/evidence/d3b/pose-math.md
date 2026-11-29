# D3b checkpoint: shared pose mathematics

2026-11-26, Linux x64, registered `feature/2d-suite` worktree. Started clean at
`52717fdbb2921089d83d0d451aaa6fc66ca4a266`; reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. Read the Desktop
roadmap, source `tallow-dev/AGENTS.md`, suite `ARCHITECTURE.md`, D2 contract and
previous D3b evidence. Verified registration, branch, cleanliness and ancestry
using `git status --short --branch`, `git log -4 --oneline`,
`git worktree list --porcelain` and `git merge-base --is-ancestor`.
No setup needed; no other checklist item started.

**D3b remains incomplete.** These internal primitives prepare the D2 shared
pose coordinator; they do not install it or expose a nonfunctional public
Transform policy. The [remaining gates](execution.md#remaining-blockers-to-completing-d3b)
still apply. Local commit ID is recorded in the Desktop roadmap.

## Implemented and verified

`Engine/src/Physics/PhysicsPose.bf` implements a typed owner resolver and pure
capture/merge operations. Runtime snapshots are ordinary internal structs,
without authoring/serialization attributes or backend pointers. Inputs and
outputs use existing Vector3/Quaternion and the typed PhysicsPose2D contract.

- Resolve Auto from eligible components, preferring 3D, then 2D, then Transform.
  Readiness is separate: failed registration/provider availability freezes the
  selected owner instead of silently choosing an alternate. Explicit unavailable
  owners and invalid policies produce typed errors. The entire nonowner body is
  classified as a follower. All 64 policy/eligibility/readiness combinations pass.
- Capture normalized rotation as `residual * qZ(angle)`, preserving quaternion
  sign equivalence and the nearest prior unwrapped angle. Singular twist norm
  below 1e-6 retains history or uses zero on first capture. Scaling before
  quaternion normalization avoids finite-input overflow.
- Merge 2D XY/angle while retaining captured world Z, residual tilt and signed
  local scale. Merge 3D world position/rotation while retaining input scale.
  Transform ownership ignores both solver candidates. Invalid authoritative
  values fail rather than transferring authority or accepting follower data.
- Host tests cover 2,048 tilted/signed quaternion round trips, eight forward
  turns and reversal through negative turns, singular twist/history, finite
  quaternion overflow, invalid rotations/angles/positions/scales, and source
  channel selection. Real Rapier2D shape query verifies the +X-to-+Y quarter-turn
  convention; 120 actual solver readbacks preserve off-plane channels on merge.
- An actual Scene/Transform adapter checks world-space merge application through
  invertible tilted/uniformly scaled parents, preserve-world parent/unparent,
  local-preserving reparent, a teleport and parent movement **before capture**.
  It uses existing Transform setters manually. This is not a test of bodies
  attached to one GameObject, a single scheduled writer, teleport velocity
  retention, singular/sheared collider parents or post-capture edit queuing.

`Physics2DTest` runs the focused gate, which prints
`D3b pose-math RESULT PASS (coordinator not installed)` to distinguish it from
full D3b conformance. No production Transform writers, body registration or
scene schedules changed. No D3c gameplay callback work was started.

## Commands and results

Commands from suite root, final exit status 0. Linux x64 Debug/JIT only.
Logs have trailing whitespace normalized for repository checks.

| Command | Result |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](pose-math/engine-build.txt): native/Beef/managed runtime/language service passed; regenerated 731 bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff. Existing shaders reused. |
| `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | [Final launcher/engine build](pose-math/beef-build.txt), including provider readback test added after full build |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gate](pose-math/scene-test.txt): pose math, prior contact-state/provider/event checks and D3a PASS; intentional missing-provider diagnostic |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](pose-math/baseline-headless.txt): y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy PASS |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](pose-math/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](pose-math/exporter-build.txt) PASS; imported `tools/dotnet_sdk.py` to select existing SDK |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-pose-jet9qgjo/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](pose-math/export-packed.txt) PASS; fresh temporary output |
| Exported `./SuiteBaseline3D --headless --physics2d-test` | [Packed host gate](pose-math/packed-scene-test.txt) PASS |
| Exported `./SuiteBaseline3D --headless --frames 9000` | [Packed D1 baseline](pose-math/packed-baseline.txt) PASS |
| Source/staged diff review, `git diff --check`, `git diff --cached --check`, local Markdown links, reviewed-baseline ancestry | PASS |

Initial Beef compile diagnosed short-circuit output-variable scope, immutable
parameter/local writes and remainder/ternary precedence. Fixed with explicit
locals, mutable copies and parentheses; the next build and first runtime gate
passed. Added the real provider readback test, rebuilt successfully, then ran
the final gates above. No unresolved compiler/runtime failure. No native
provider changes; native sanitizer suites were not repeated for this pure Beef
change. No new managed API; regeneration leaves tracked bindings unchanged.

## Exact remaining work

Resume D3b by reusing these primitives and the existing typed contact collector.

1. Implement dedicated ECS Rigidbody2D/Collider2D/joint authoring, registration,
   lifecycle, GameObject/body mapping and component diagnostics. Coexist with
   3D components on one entity; integrate project layers and collider validity.
2. Add persisted shared Transform owner policy and resolved/effective state.
   Split 3D prepare/solve/readback; implement backend motion changes and proven
   post-solve follower contact/query refresh without a second integration.
   Use the resolver/capture/merge primitives from a single scheduled commit.
   Never treat a failed Resolve/Capture/readback/Merge as permission to publish.
3. Implement ownership transitions, interpolation reset, teleport velocity
   semantics, parent validity and post-capture edits. Test real same-GameObject
   bodies under both ownership directions, teleports, reparenting, moving,
   singular/sheared parents, and off-plane pose retention. The math/adapter
   gate above does not replace these integration tests.
4. Place contact capture after final follower refresh; map typed contacts to
   authored entities. Add shared-pattern managed component/action/query APIs,
   degree conversion, regeneration, diagnostics and engine/editor debug drawing.
5. Implement/test scene/prefab schema and component/owner/reference persistence,
   project reload, standalone conformance and each listed feature with authored
   components in mixed scenes. D3c callback dispatch stays a separate item.

No complete D3b PASS, interactive editor, loose export, NativeAOT, network/replay,
combined Rapier3D runtime or non-Linux claim. D13a full supported matrix remains
pending. D3b stays unchecked, checklist text unchanged, no next item started.

Source preservation: `tallow-dev` remains dirty `dev` ahead 4 at the reviewed
pin; `git -C /home/zerker24/GitWorktrees/tallow-dev diff --binary | sha256sum`
is unchanged at `6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Rapier keeps its four dirty binding files and `tallow-wip/`; no source/compiler
worktree was edited. Removed only launcher's generated local `engine` line
from the baseline project; all baseline fixture bytes match HEAD. Suite is
committed locally and clean.

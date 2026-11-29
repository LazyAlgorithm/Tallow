# D3b checkpoint: guard shared physics poses against unusable parents

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `a6dd126360988b62cac97d31708d66bd9177bd65` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract and [point-force checkpoint](point-forces.md), including the
[source-change persistence prerequisites](source-changes.md). The reviewed
baseline remains an ancestor; no setup or source worktree changes needed.

## Change

The existing pose mathematics already decomposes world rotation, preserves
residual tilt/Z/local scale, resolves owners and merges candidates. This change
adds `PhysicsPoseMath.CaptureTransform` and `CommitTransform`, internal adapters
for the pending coordinator, and the typed `InvalidParent` error.

`Matrix4.Inverse` silently returns identity when its determinant is too small.
The physics adapter refuses that unusable parent frame instead of interpreting
world coordinates as local coordinates. It checks finite frame/inverse entries
and both linear inverse products within 1e-3 of identity. This deliberately also
rejects poorly conditioned frames whose float inverse cannot meet that bound;
it does not promise support for every mathematically invertible matrix.
Ancestor local rotations are validated before cached normalization can conceal a
zero quaternion. A candidate world-to-local position that overflows and an
unrepresentable local rotation also fail before either pose channel is written.

Successful publication normalizes the candidate rotation and calls the existing
shared `SetPositionAndRotation` once. It preserves the current author-owned local
scale. Capture and failed publication leave local data and Transform version
unchanged. Restoring a usable hierarchy permits capture/publication again.
Reflected and sheared invertible frames remain valid for this shared-pose adapter;
planar shape validity under shear/tilt needs a separate authoring check.

This does not install the Scene coordinator, persist owner policy, disable a
provider body, arbitrate writers, detect/queue edits after capture, or implement
same-GameObject mixed-body conformance. Scene still solves worlds separately.
The coordinator must use these adapters at capture/publication and handle errors
by freezing simulation with a diagnostic, including validating before solve.
The generic Transform and matrix inversion behavior remain unchanged.

## Coverage and verification

Linux x64 Debug/JIT only. Commands from suite root unless stated. Logs are in
[pose-parent/](pose-parent/).

- The existing 100-tick adapter test now calls the guarded methods and verifies
  exactly one shared setter (two channel version increments) per commit, including
  teleports, parent movement, unparent/reparent, Z/tilt/local scale preservation.
- Nine invalid parent cases cover each zero scale axis, a singular ancestor,
  the matrix inverse's tiny-determinant identity fallback, infinite scale,
  NaN translation and zero direct/ancestor rotation. Capture returns a typed
  error; publication preserves both local channels, scale and version.
- Recovery uses a rotated, reflected, nonuniform and sheared hierarchy. Additional
  cases cover candidate-specific local position overflow, invalid solver rotation,
  null Transform, normalized root publication and preservation of scale after
  the existing keep-world unparent operation.

The first build exposed Beef short-circuit expression-local variable scope;
declared the output quaternion outside the condition. See [diagnostic](pose-parent/build-initial.txt).
The initial host run exposed two fixture expectations: resetting parent scale
can increment child version, and keep-world unparent decomposes signed scale.
The final checks snapshot version/scale after those existing operations. See
[initial run](pose-parent/scene-initial.txt). Neither required a production workaround.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean registered intended worktree, branch and ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Final full build](pose-parent/engine-build-verified.txt) PASS; 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](pose-parent/scene-test.txt) PASS new parent and prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](pose-parent/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](pose-parent/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](pose-parent/exporter-build.txt) PASS; SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](pose-parent/export-packed.txt) PASS; [exact command](pose-parent/export-command.txt), [destination](pose-parent/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](pose-parent/packed-scene-test.txt) and [baseline](pose-parent/packed-baseline.txt) PASS |
| Gate assertions, baseline/source preservation, ancestry, evidence links, append-only roadmap and whitespace | [Verification](pose-parent/verification.txt) PASS |

Host/packed D1 retain settled y=0.4800, Ground contact, trigger Enter/Exit,
ray/hierarchy, Start once and Destroy. Existing compiler warnings and expected
refusal diagnostics remain. Actual combined Rapier3D gates SKIP (archive not
linked). Existing project/scene/prefab round-trip gates pass; authored planar
persistence remains absent. Native/provider code unchanged; native sanitizer
suites were not repeated. Interactive editor, new loose export, NativeAOT,
replay/networking and non-Linux execution remain unverified. Full supported
build/execution matrix stays D13a.

## Exact remaining work

1. Persistence prerequisites from [source changes](source-changes.md): immutable
   whole-world preparation/staging/publication, rollback/crash recovery/cleanup,
   emptied-cell deletion, failed restoration, termination/external-writer races,
   real asset completion, immediate preview invalidation/offline reassignment,
   global cross-cell/orphan handling, revision activation, transactional project
   metadata, selected-engine/player compatibility and idempotent migrations.
2. Dedicated ECS Rigidbody2D/Collider2D/Joint2D authoring/runtime data beside 3D,
   shared registration/queries/lifecycle/validation/layers/body mapping, material
   assets and joints, scene/prefab/project persistence. Wire completed live backend
   controls and point actions into authored synchronization; compound mass and
   per-collider materials remain unfinished.
3. Persist Transform ownership; implement Scene capture/prepare/solve/readback/
   follower-refresh/single-commit coordinator. Use the new adapters to reject
   unusable hierarchy frames before solving/writing, freeze affected simulation
   with a diagnostic, and recover explicitly. TransformData still has no owner;
   Scene still solves worlds separately. Complete late-edit handling, follower
   listener/material/recontact/waking/recovery/action authority, including point
   actions, and Rapier3D support or explicit mixed-owner rejection. Surface CCD
   limitations. Adapters alone do not enforce one writer per tick.
4. Managed APIs/degree conversion/bindings, complete authored-feature host/player
   conformance, same-GameObject both-body teleports/parenting/off-plane/ownership
   transitions/follower-joint tests, dimension-local contacts/queries, debug draw,
   teardown and error diagnostics. D3c callback dispatch remains separate.

Do not repeat completed decomposition, guarded adapter checks, live backend
controls/point actions or prior verified streaming fixes. Generate full bindings
before compiling Player. D3b remains unchecked with identical checklist wording;
no other item started.

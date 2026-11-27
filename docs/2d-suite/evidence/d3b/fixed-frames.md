# D3b checkpoint: independent fixed-joint anchor frames

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `926405d806c4f7f3479b36a74e9df74b4b39ce51`.
Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted
[D2 contract](../../architecture.md), [collider-frame checkpoint](collider-frame.md)
and [persistence prerequisites](source-changes.md). Reviewed-baseline ancestry
verified; source/compiler/provider worktrees remain intact.

## Change and limits

The existing `CreateJoint(Fixed)` places both anchor rotations at zero, so a
fixed constraint drives the bodies toward equal angles. That behavior cannot
retain an arbitrary authored relative rotation. `PhysicsWorld2D.CreateFixedJoint`
now accepts two independent body-local anchor poses, in metres/radians, through
the additive `tn_physics2d_fixed` entrypoint. The constraint makes
`world(bodyA) * frameA == world(bodyB) * frameB`. Choosing matching world anchor
poses retains the bodies' initial relative pose. Creation never teleports bodies;
mismatched anchors are corrected by the subsequent solver. Collider-local
rotation/offset remains independent of the joint/body frame.

The implementation reuses the existing joint insertion path, dynamic-endpoint
requirement, contact policy, debug draw, world-scoped identity and endpoint
teardown. Nonfinite fields, null frames, invalid booleans, same/stale/foreign
endpoints and pairs without a dynamic body are refused before insertion. The
unavailable-provider stub links and fails safely. Existing fixed-joint calls keep
their zero-angle behavior; no descriptor layout or managed ABI changes. No
upstream provider changes.

This is provider joint coverage, not an authored Joint2D component or persisted
owner implementation. No dedicated body/collider/joint schema, synchronizer,
single-writer Scene coordinator, managed API, editor authoring, migration or
D3c callback dispatch was added. Live fixed-frame edits and reaction-force
reporting are not exposed. Effective kinematic endpoint tests operate through
the world API, not same-GameObject mixed-body integration.

## Verification

Linux x64 Debug/JIT only. Logs: [fixed-frames/](fixed-frames/).

- Native: six static/kinematic/dynamic anchor and reversed-endpoint cases with
  different body rotations and nonzero independent local anchor positions/angles.
  Retain coincident world anchor frames under gravity, linear/angular impulses,
  and a translating/rotating kinematic carrier. Check offset/rotated geometry,
  no creation teleport, debug lines, contact suppression, motor rejection, late
  recreation and endpoint teardown. Separate overlapping cases verify both
  contact policies. The legacy zero-angle fixture still aligns body angles.
- Invalid calls preserve joint count, sleeping body pose and pair-event count;
  cover every local frame field with NaN and both infinities, null frames/world,
  malformed booleans, missing/same/foreign/stale endpoints and static/kinematic
  pairs. Cross-world joint destruction and repeated removal fail safely.
- Host and packed player: exercise the Beef ABI, a quarter-turn relative pose,
  gravity/impulses, transition of the carrier to kinematic motion, rotating target
  following, invalid frames, debug/contact policy and endpoint teardown.
  Prior corresponding D3b/D3a gates pass. D1 keeps y=0.4800, Ground contact,
  trigger Enter/Exit, ray, hierarchy, one Start and Destroy.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended checkpoint, registration/ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native suite](fixed-frames/native.txt) PASS, GCC C++20 warnings-as-errors |
| Same command `--sanitize` | [ASan/UBSan/leaks](fixed-frames/native-sanitize.txt) PASS, Clang; Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](fixed-frames/engine-build.txt) PASS, 731 bindings regenerated, unchanged ABI `7d53a43cda9c2060` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](fixed-frames/scene-test.txt) PASS |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](fixed-frames/baseline-headless.txt) PASS |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](fixed-frames/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](fixed-frames/exporter-build.txt) PASS; SDK selected through tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](fixed-frames/export-packed.txt) PASS; [exact command](fixed-frames/export-command.txt), [output](fixed-frames/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](fixed-frames/packed-scene-test.txt) and [baseline](fixed-frames/packed-baseline.txt) PASS |
| C11 header include, Python syntax, gate/baseline/source/ancestry/roadmap/link/whitespace assertions | [Verification](fixed-frames/verification.txt) PASS |

The initial sanitizer build rejected an unused constant in the new test under
Clang Werror ([log](fixed-frames/native-sanitize-initial.txt)); removed it and
reran the full suite successfully. No production compile/runtime failures.
Existing warnings/refusal diagnostics remain. Actual combined Rapier3D gates
SKIP (archive not linked). Interactive editor, new loose export, NativeAOT,
replay/networking, authored planar persistence and non-Linux execution remain
unverified. Full supported build/execution matrix stays at D13a.

## Exact remaining work

1. Resume [source-change persistence prerequisites](source-changes.md): immutable
   whole-world staging/publication, complete rollback/crash recovery/cleanup,
   deletion/restoration/termination/external-writer races, real asset completion,
   immediate preview invalidation/offline reassignment/global orphan handling,
   revision activation/transactional metadata/selected-engine gates/idempotent
   migrations. Do not repeat verified streaming fixes.
2. Dedicated authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D,
   shared lifecycle/queries/validation/layers/body mapping, material assets/joints
   and full scene/prefab/project persistence. Wire live controls and point actions
   into synchronization. Use the full collider geometry preparation overload and
   forward its local angle; implement disable/diagnostic/recovery. Compound mass
   and per-collider materials remain. Authored fixed joints can now pass two
   local poses to `CreateFixedJoint`; public degrees still need conversion.
3. Persist shared Transform ownership and install Scene capture/prepare/solve/
   readback/follower-refresh/single-commit coordination, guarded pre-solve parent
   validation, freeze/recovery, late-edit handling, follower listener/material/
   recontact/waking/recovery/action authority and Rapier3D support or explicit
   mixed-owner rejection. TransformData still has no owner policy; Scene still
   solves worlds separately. Surface provider CCD limits.
4. Managed component/query APIs/degree conversion, regenerated bindings, full
   authored-feature and same-GameObject both-body teleport/parent/off-plane/
   owner-transition/follower-joint host/player conformance, dimension-local
   contacts/queries, debug draw, teardown and errors. D3c dispatch stays separate.

Do not repeat verified fixed-frame/reflected-frame/geometry/pose adapters, live
controls, point actions or streaming fixes. Full binding generation precedes
Player compilation. Checklist unchanged and unchecked; no other item started.

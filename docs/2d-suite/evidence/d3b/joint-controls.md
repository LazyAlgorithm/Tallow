# D3b checkpoint: live planar joint limits and motors

Verified portion, 2026-11-27. **D3b remains open.** Resumes the clean registered
`feature/2d-suite` at `1eb7263cbcc6f20cbbba43a6fa3f435b8e5f3b02`.
Reviewed baseline `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry
verified. Read the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md,
accepted D2 contract and [previous checkpoint](atomic-scene-save.md).
No setup needed; source worktrees remain intact.

## Change and boundary

The existing five planar joint kinds only exposed creation/removal, with no
hinge/slider limits or motors. `PhysicsWorld2D.ConfigureJoint` now replaces
hinge/slider travel limits and position/velocity motor controls on a live joint.
The native additive ABI borrows a 36-byte descriptor for the call. Hinge values
use radians/radians per second; slider values use metres/metres per second along
its existing local X axis. Motors use force-based stiffness/damping with a maximum
force in N or torque in Nm. Public component angle conversion remains future work.

Both enable flags are replacements, so limits and motors can be disabled live.
All floats must be finite (even disabled), the limit interval ordered and
stiffness/damping/maximum force nonnegative. A zero maximum force prevents driving.
Validation and edits occur on a copied provider descriptor before one SetDesc;
anchors, frames and collision policy are retained. Successful edits reset cached
limit/motor impulses and queue connected bodies to wake at the next solve.
Invalid input never changes settings or wakes a sleeper. No extra integration,
contact publication or Transform writes are introduced.

`PhysicsJointError2D` distinguishes success, invalid/stale/foreign joint,
unsupported kind, invalid settings, provider failure and unavailable provider.
Fixed/rope/spring joints explicitly refuse these hinge/slider controls; their
existing configuration remains available at creation. Body teardown removes
attached joints, so later edits fail as stale. The no-provider bridge keeps the
new symbol linkable and returns unavailable. No public C# API or generated ABI
change; full binding generation still ran.

This is provider functionality, not authored Joint2D components, the pose
coordinator, editor controls, persistence, or D3c callback dispatch. No complete
D3b feature conformance is claimed.

## Verification

Linux x64 Debug/JIT packed only; commands from the suite root unless stated.
Raw log trailing whitespace normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint/registered branch/ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native tests](joint-controls/native-test.txt) PASS, GCC C++20 warnings-as-errors |
| Same command with `--sanitize` | [Clang ASan/UBSan/leak tests](joint-controls/native-sanitize.txt) PASS; native bridge instrumented, pinned Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full engine build](joint-controls/engine-build.txt) PASS, native/Beef/managed/language service; 731 regenerated bindings, ABI `7d53a43cda9c2060`, no tracked generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](joint-controls/scene-test.txt) PASS, new joint-controls and every prior D3b/D3a gate |
| Same launcher/project with `--headless --frames 9000` | [D1 baseline](joint-controls/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](joint-controls/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](joint-controls/exporter-build.txt) PASS; SDK selected by existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](joint-controls/export-packed.txt) PASS; [exact destination](joint-controls/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](joint-controls/packed-scene-test.txt) PASS |
| In export: `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](joint-controls/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions, C11 header syntax, source/whitespace/link review, tracked baseline fixture bytes, source dev fingerprint and baseline ancestry | PASS; [verification](joint-controls/verification.txt) |

New native tests exercise both joint kinds at both travel bounds, forward/reverse
velocity motors, convergence of position motors, zero force cap, live limit/motor
disable, retained contact exclusion, null/NaN/infinite/reversed/negative/nonboolean
settings, no partial publication, sleep/wake, stale/foreign handles and body/joint
teardown. Real Beef CRepr tests cover both joint kinds' live limits and motors,
next-solve waking, contact exclusion and typed errors. All previous native and
engine gates reran. Initial native test incorrectly expected immediate waking;
[pinned-provider evidence](joint-controls/native-initial.txt) recorded that failure.
Source inspection found SetDesc queues wake through the joint set; the contract
and test now explicitly require waking at the next solve. No implementation fix
was needed for that failure. Subsequent native/sanitizer/host/packed tests passed.
Expected format/save/Missing2D diagnostics remain. Real combined Rapier3D engine
gates explicitly SKIP because its archive is absent.

## Exact remaining work

1. Resume [atomic-scene-save.md](atomic-scene-save.md)'s persistence prerequisites:
   transactional streamed-world saves including loaded/held/unloaded cells,
   Save As and stand-ins, failure propagation and in-memory rollback; project/export
   minimum-engine metadata and launcher/tool refusal; ordered shared migrations.
   Verify interruption, then owner field defaults/validation and round trips.
   Unknown future minors remain refused; single-file directory power-loss
   durability is not established.
2. Dedicated ECS Rigidbody2D/Collider2D/Joint2D data, handles and lifecycle on the
   same ordinary GameObject as 3D components: typed registration/queries,
   enable/structural changes, validation, body/object mapping and layer filters.
   Wire the tested joint controls into authored settings with degree conversion;
   custom slider axes, break forces and further joint controls remain unimplemented.
3. Install Scene capture/prepare/solve/readback/final follower refresh/single
   PhysicsPoseCommit. Preserve authority on failure, acknowledge Transform
   versions, queue late/ancestor edits, reset interpolation/rollback on ownership
   and effective-motion changes. Scene still solves worlds separately;
   TransformData still has no owner policy.
4. Finish listener validation/material policy, boundary-persistent recontact
   provenance, Rapier3D support or explicit mixed-owner rejection, provider-failure
   recovery, old/new follower endpoint waking, cache invalidation and final
   contact/query refresh without another solve.
5. Test actual same-GameObject bodies with both owners, velocity-retaining
   teleports, parenting/reparenting, moving/singular/sheared ancestors, residual
   tilt/off-plane pose, transitions and joint limits involving followers.
6. Map final contacts/queries to authored objects; common-pattern managed APIs,
   debug draw/diagnostics, regenerated bindings, complete authored-feature host
   conformance, component/project/prefab persistence and standalone mixed-world
   delivery. D3c gameplay callback dispatch remains separate.

Full authored D3b conformance, owner/body/joint persistence, interactive editor,
loose export, NativeAOT, replay/networking, combined real Rapier3D and non-Linux
remain unverified. Full supported build/execution matrix stays at D13a. D3b stays
unchecked; no other item started. Finish binding generation before compiling Player.

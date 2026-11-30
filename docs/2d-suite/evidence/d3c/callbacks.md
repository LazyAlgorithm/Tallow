# D3c — planar gameplay callbacks

2026-11-30, Linux x64 Debug/JIT, `tallow-dev` worktree on `dev` (authoring
checkpoint `551b9726` plus this change). Read the generated step context,
`ARCHITECTURE.md`, the D3b listener/material record and the contact/behaviour
sources before editing.

## Changes

- `Engine/src/Scene/Component.bf`: six new virtuals —
  `OnCollisionEnter2D`/`Stay2D`/`Exit2D` and `OnTriggerEnter2D`/`Stay2D`/
  `Exit2D`. `Collision2D` (`Engine/src/Physics/Collision.bf`) carries the other
  object, XY `point`/`normal` (out of the other object towards this one) and the
  solver's accumulated normal `impulse` for that pair.
- `Engine/src/Physics/PhysicsContacts2D.bf`: `Dispatch()` walks the tick's
  ordered transition entities (copied first, so a callback may clear or
  recapture), resolves each side through the scoped `Bodies2D` registry, checks
  active hierarchy, component presence and enabled state before every callback
  (so destruction/removal mid-dispatch stops the rest), and classifies sensor
  pairs to the trigger family. Unbound native/test bodies never report.
- `Engine/src/Scene/Scene.bf`: `Tick.Physics` records whether this tick's
  `Contacts2D.Capture` succeeded and dispatches 2D callbacks after the existing
  3D `Physics.DispatchContacts`, so a failed/withheld capture cannot replay the
  previous tick's transitions, replays stay silent, and 3D callbacks always
  precede 2D in a mixed tick.
- `Engine/src/Scripting/CSharpBehaviour.bf` + `CSharpRuntime.bf`: the six 2D
  overrides forward through the existing shared contact record (`ContactKind`
  7–12; XY point/normal, impulse in the shared scalar slot).
- `Managed/Tallow.API/Script.cs` + `Collision.cs`: managed virtuals and
  `Collision2D`. One script implements 2D, 3D or both families with no extra
  boilerplate.
- `Managed/Tallow.ManagedRuntime/NativeEntrypoints.cs`: kinds 7–12 dispatch to
  the managed 2D virtuals.

## Verification

| Command (worktree root) | Result |
|---|---|
| `BeefBuild -workspace=. -config=Debug -platform=Linux64` | PASS |
| Engine SDK `dotnet build Managed/Tallow.API` and `Managed/Tallow.ManagedRuntime` | PASS |
| `Tallow.Build.dll --project tests/fixtures/2d-suite-baseline --engine-root .` | PASS |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | 91 `RESULT PASS`, 0 `FAIL`, including `D3c RESULT PASS` and every prior gate ([scene-test](scene-test.txt)); the pre-existing Debug static-teardown trap exits 133 after all output |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --scene Scenes/Callbacks2D.tscene --headless --frames 9000` | `D3c managed RESULT PASS` ([managed callbacks](managed-callbacks.txt)) |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000` | unchanged D1 baseline `y=0.4800` and `D3b5 managed-authoring RESULT PASS` ([baseline](baseline-headless.txt)) |

`Engine/src/Physics/PhysicsCallbacks2DTest.bf` (run from `--physics2d-test`)
covers: enter/stay/exit once per pair reported to both sides; trigger
enter/stay/exit with order around the floor contact; 3D-before-2D dispatch in a
mixed tick; normals pointing out of the other object; finite nonnegative
impulse; compound bodies reporting one callback per body pair across three
colliders; disabled components and inactive objects receiving nothing and
re-enabling during contact resuming with Stay (no duplicate Enter); destroying
the other object inside Enter without breaking the tick and a later exit with
no object; stop/start recreating the world without replaying pairs; a prefab
instantiated through `SceneSerializer` reporting through the same dispatch; and
one script on a mixed object receiving only each dimension's peer while 3D-only
and 2D-only peers receive only their own family.

`tests/fixtures/2d-suite-baseline/src/Scripts/Callback2DProbe.cs` builds a
planar floor/ball, a trigger pair, a 3D pair and a destruction pair from C#,
then checks the managed virtuals, typed XY data, impulse, typed isolation and
mid-callback destruction from a 200-tick fixed-update driver. The new
`Scenes/Callbacks2D.tscene` only holds that driver object; the default
`Baseline3D` scene and project are unchanged.

## Limits

- Linux x64 Debug/JIT only; the full supported target matrix remains D13a.
- Callback dispatch follows the existing 3D timing (end of the real
  `Tick.Physics`, never a replay) and fires for both endpoints of a bound pair.
  No gameplay callback for unbound/native-only bodies.
- `CameraRender`/network determinism and the D13a matrix remain separate.

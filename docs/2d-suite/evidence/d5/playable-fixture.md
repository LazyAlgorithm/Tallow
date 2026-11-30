# D5g — Playable 2D fixture and editor/player comparison

## Change

- `tests/fixtures/2d-suite-baseline/src/Scenes/Playable2D.tscene` (new): an orthographic camera,
  a static `Ground` (SpriteRenderer + static `Rigidbody2D` + `Collider2D`), and a `Falling Sprite`
  (SpriteRenderer + dynamic `Rigidbody2D` + `Collider2D` + the C# script below). Object IDs are
  separate from `Baseline3D.tscene`, which is unchanged.
- `tests/fixtures/2d-suite-baseline/src/Scripts/Playable2DProbe.cs` (new): records the first
  `OnCollisionEnter2D` (fixed tick and the other object's name). After 240 fixed ticks it prints
  `D5g playable RESULT PASS|FAIL` with the raw float bits of the sprite's position, so runs can be
  compared exactly.
- `Engine/src/Physics/PlayableFixture2DTest.bf` (new, run from `--physics2d-test`):
  - **Save/reopen:** builds the same fixture in code with a native callback probe. It saves the
    scene to disk, reopens it, and checks that the reopened scene saves to identical text. Both
    the authored and reopened scenes then play with the editor's snapshot/restore Play. The
    sprite lands once on `Ground` and rests at y ≈ -2.2 on z = 0. The two scenes give
    bit-identical outcomes. A second Play after Stop repeats them exactly and leaves the saved
    text unchanged.
  - **Mixed-entity prefab:** one object carries MeshRenderer, a 3D `BoxCollider`, SpriteRenderer, a
    static `Rigidbody2D` and a `Collider2D` (membership 4), plus a sprite child. It goes through a
    `.tprefab` file, `Prefab.Create`, a scene save and a reopen with every field and the child
    preserved. A falling sprite whose mask is 4 lands on the instance's planar collider. The
    callback names the instance, and the reopened scene plays identically.
- No engine runtime, serialized field, binding or format change.

## Verification

All result lines: [playable-results.txt](playable-results.txt).

- BeefBuild Debug Linux64: PASS.
- `TallowLauncher --game --project tests/fixtures/2d-suite-baseline --headless --physics2d-test`:
  `D5g fixture save/reopen`, `D5g mixed prefab` and `D5g playable fixture RESULT PASS`; all prior
  gates PASS (`D3a RESULT PASS`). Exit 133 is the known Debug teardown trap.
- Gameplay compile `dotnet Tallow.Build.dll --project … --engine-root …`: 0 errors.
- Editor vs player, on the same fixture:

  | Run | Result |
  |---|---|
  | Beef headless gate | enter=1 tick=56 other=Ground y=-2.2001 |
  | Launcher `--game --scene Scenes/Playable2D.tscene --headless --frames 9000` | PASS tick=56 x=BF800000 y=C00CCE3E |
  | Editor: scratch copy, `--editor --scene … --save-scene`, reopened and saved again (byte-identical), then `--play --frames 900` | PASS tick=56 x=BF800000 y=C00CCE3E; scene file unchanged after Play |
  | Exported Linux player (Debug, JIT, `game.tpak`) built from that editor-saved copy, `--headless --frames 9000` | PASS tick=56 x=BF800000 y=C00CCE3E |
  | Same exported player, windowed Vulkan (RTX 3070), `--frames 900 --screenshot` | PASS, same bits; [playable-player.png](playable-player.png) shows the blue sprite resting on the grey ground |

- Baseline `--headless --frames 9000`: `D1 RESULT PASS y=0.4800` and `D3b5 managed-authoring RESULT
  PASS`, exit 0. The fixture `project.tallow` that the runs rewrote was reverted.

## Notes

- A `Collider2D` without a `Rigidbody2D` is not simulated: it does not act as an implicit static
  body. The mixed entity therefore carries a static `Rigidbody2D`, the same as the fixture's
  ground. This is existing behaviour and was not changed here.
- An editor save writes every field in full, so the saved file differs from the hand-written
  minimal scene. Reopening it and saving again gives byte-identical output.

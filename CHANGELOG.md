# Changelog

Notable changes to Tallow.

## Unreleased

### Added: the 2D suite

Details, formats and limits are in the [2D guide](docs/2d-suite/guide.md).

- 2D scenes: pixel-perfect orthographic cameras, camera stacks and viewports, the **New 2D Scene** template.
- Sprites: sheets, slicing, atlases, nine-slice, sorting layers and batching.
- 2D lights and normal-mapped sprites.
- Tile sets, tilemaps with collision and auto-tiling.
- Frame animation (`Animator2D`) and 2D skeletal animation with skins, meshes and constraints.
- 2D physics with Rapier2D (Linux, Windows and macOS) or Stampede2D (every platform): bodies, colliders, joints, ray
  casts and C# callbacks, alongside 3D physics on the same objects.
- Editors: Image (raster, vector and normal maps), Sprite, Tilemap, 2D Animation, and 2D Rig & Animation, each with a
  script form.
- C# APIs for 2D bodies, queries, animation and skeleton posing.
- C#: `NetworkIdentity.VisualPosition`, where a networked object is drawn this frame.
- Profiler markers and counters for 2D.
- `--input-script` input replay and `--window-size`.

### Changed

- 3D contact callbacks of different body pairs in one tick now arrive in body order, not solver thread order.
- Builds without a 2D physics provider warn once per Play.
- **Looking around with the mouse is slower in networked games** (half as fast at 60 frames a second), because each
  movement used to be counted more than once. Raise `InputActions.LookSensitivity` if a game was tuned to the old speed.
- In a network session, clips, controller states, materials and sounds of objects a script makes while playing stay on
  the machine that made them, as switches, lights and particles already did. To share a character's animation, put its
  model in the player's prefab, or play the clips on every machine.

### Fixed

- `[Sync]`, `[Saved]` and UI-bound texts longer than 200 characters were cut short. Saves now keep any length; a
  `[Sync]` text can have 60,000 bytes, and a longer one is reported in the log.
- The mouse and controller turned a networked player further at low frame rates, and the built-in character twice as far
  with no session as in one.
- A game with 3D physics could freeze at random, usually for a few hundredths of a second but sometimes for one or two
  seconds, when one of Jolt's threads was slow to wake.
- C# `CharacterController.Teleport` did nothing before the character's first physics step.
- An `Animator` without a controller did not find the clips inside a rigged model: `Play` and `HasClip` now do, and
  `Speed`, `CurrentClip`, `IsFinished` and Default Clip work with them.
- What a script asked of an `Animator` in `Start` was lost, and `.tanim` clips did not move a model made while playing.
- An Animator Controller stayed in the pose of a `.tanim` state after moving on to one of the model's own clips.
- In a network session, a change of clip, state, material or sound on an object only one machine had could land on a
  different object on another machine.
- Players who joined late did not get an Animator Controller's state and parameters, and layer weights were not shared.
- `--game --project` ignored the project's `escapeQuits = 0`.
- Possible crashes when tools and tests exit.
- Web builds: 32-bit compile errors and a stale C# binding manifest.

### Known limits

- No networked 2D bodies. Rapier2D is not available on the web, Android or iOS.
- Windows is checked under Wine only; macOS and iOS are not checked.
  See the [support matrix](docs/2d-suite/guide.md#support-matrix).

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
- 2D physics with Rapier2D (**Linux x86_64 only**): bodies, colliders, joints, ray casts and C# callbacks, alongside
  3D physics on the same objects.
- Editors: Image (raster, vector and normal maps), Sprite, Tilemap, 2D Animation, and 2D Rig & Animation, each with a
  script form.
- C# APIs for 2D bodies, queries, animation and skeleton posing.
- Profiler markers and counters for 2D.
- `--input-script` input replay and `--window-size`.

### Changed

- 3D contact callbacks of different body pairs in one tick now arrive in body order, not solver thread order.
- Builds without a 2D physics provider warn once per Play.

### Fixed

- Possible crashes when tools and tests exit.
- Web builds: 32-bit compile errors and a stale C# binding manifest.

### Known limits

- No 2D physics on Windows, web, Android, macOS or iOS; no networked 2D bodies.
- Windows is checked under Wine only; macOS and iOS are not checked.
  See the [support matrix](docs/2d-suite/guide.md#support-matrix).

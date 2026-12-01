# Mixed 2D and 3D sample

The main 2D suite sample. Run a copy of this folder (see the
[2D guide](../../../docs/2d-suite/guide.md#sample-projects)): the launcher writes your engine path into
`project.tallow`. Scenes are in `src/Scenes`, scripts in `src/Scripts`. Most scripts are checks that print a
`RESULT PASS` or `RESULT FAIL` line.

| Scene | Shows |
| --- | --- |
| `MixedContent` | start here: vector-authored UI art, a lit sprite, a tilemap, frame and skeletal animation, audio, UI and input. `src/mixed-content.input` replays it with `--input-script` |
| `MixedAuto3D`, `MixedPlanarOwner` | one object with 3D and 2D bodies; which world drives its pose |
| `MixedRuntime` | adding, changing and removing bodies while playing; world isolation |
| `MixedLifetime` (with `MixedLifetimeAdd`, `MixedLifetimeAway`) | additive scenes, prefabs and destruction |
| `MixedRender` | sprite and mesh sorting, cameras, pixel snapping, and the sprite shader diagnostic |
| `MixedNetwork` | what a network session reports for 2D bodies (unsupported) |
| `Baseline3D` | a 3D-only reference scene |
| `Callbacks2D`, `Playable2D` | 2D collision and trigger callbacks; a falling sprite |
| `Animator2DEvents`, `Skeleton2DPosing` | animation events from C#; posing a skeleton from C# |

2D physics scenes need Linux x86_64; see the
[support matrix](../../../docs/2d-suite/guide.md#support-matrix).

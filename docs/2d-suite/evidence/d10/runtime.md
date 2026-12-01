# D10: frame animation runtime and `Animator2D`

Sources: `Engine/src/Sprites/Animation2DClip.bf`, `Animator2D.bf`, gate `Animator2DTest.bf`; C# surface
`Engine/src/Scripting/CSharpAnimation2DApi.bf` and `Managed/Tallow.API/Animation.cs`.

This is the runtime part of D10. Clip authoring, preview, scrubbing and state/blend preview are in [editor.md](editor.md).

## Clips

A `.tanim2d` file is a list of frames. Each frame is a sprite sheet region or a picture, with its own duration
(0.001 to 3600 seconds), an optional pivot and any number of events (name and number).

```
tanim2d 1 0
loop once|loop|pingpong
frame sheet "Art/hero.tsprites" <regionId> "<regionName>" <duration> [pivot x y]
frame image "Art/a.png" <duration> [pivot x y]
event "step" <value>
```

An `event` line belongs to the frame above it. At most 4096 frames and 64 events per frame. Any other version and
unknown lines are refused, and a failed parse changes nothing. Saving is atomic and deterministic. Loading goes through
`AssetPack`, and export packs `.tanim2d` as text.

An animation inside a sprite sheet is also a clip: `Art/hero.tsprites#run`.

## `Animator2D`

An ECS component next to a `SpriteRenderer`: `clips` (semicolon list; `walk.tanim2d` is called `walk`,
`hero.tsprites#run` is `run`), `defaultClip`, `speed`, `controller`, `update` (`Frame` or `Fixed`).

- Direct: `Play`, `Seek`, `HasClip`. `Play` of the unfinished clip already playing does nothing; an unknown name warns
  and keeps the current clip.
- Controller: the 3D `.tcontroller` asset, with the same parameters, triggers, conditions, exit times, transition
  durations, state speed, state loop flag and blend trees. `Play` and `CrossFade` take state names.
- Read-back: `CurrentClip`, `CurrentFrame`, `CurrentState`, `StateTime`, `NormalizedTime`, `IsInTransition`,
  `IsFinished`.
- Events: `Component.OnAnimationEvent` in Beef, `Script.OnAnimationEvent` in C#.

The animator writes the sheet or picture and the pivot onto the `SpriteRenderer`, and puts the authored values back
when play stops. It runs only in play mode.

## Timing

- Playback does not depend on how time is split into updates: frames, events and transitions come out the same. The
  clock is a `double`, and an update is cut at exit times and at the end of a transition.
- The first update shows frame 0 and moves no time.
- `Fixed` animators advance after script `FixedUpdate` and before navigation and physics, by the fixed step.
- Events arrive in playback order, after the frame is on the renderer. Events raised by `Play` inside a callback arrive
  at the next update. Delivery stops if the object is destroyed or deactivated.
- `Seek`, and a blend tree changing motion, fire no events.

## Limits

- Controller Base Layer only; other layers, masks and additive blending are ignored.
- Frames are never blended. A transition switches the picture at once; its duration only holds off further transitions.
- A blend tree plays the motion with the largest weight (the first on a tie), at the same normalized time.
- At most 16 transitions per update; an update long enough to need more drops the rest.
- A very large update step skips whole loop passes beyond 64, and their events with them.
- Negative speed plays as 0.
- A missing clip counts as 1 second long for exit times and leaves the picture unchanged.
- No network synchronisation or prediction.
- The pivot override (`SpriteRendererData.overridePivot`) is run-time only and is not saved in scenes.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- `./build.sh --config Debug --jobs 8` passed; `tools/gen_csharp_components.py <catalog> --check` matches.
- `--headless --animator2d-test`: `D10 animator2d 83 checks RESULT PASS`.
- `--scene Scenes/Animator2DEvents.tscene --headless --frames 900` after building the fixture scripts with
  `Tallow.Build.dll`: `D10 managed RESULT PASS` (C# components added from code, three events in order, state
  read-back, silent seek).
- Unchanged: D1 `--frames 9000` PASS (y=0.4800), `Callbacks2D.tscene` `D3c managed RESULT PASS`, `--render2d-test`,
  `--sprite-asset-test`, `--sprite-atlas-test`, `--sprite-reference-test`, `--sprite-editor-test`, `--tilemap-test`,
  `--tileset-test`, `--tilemap-editor-test`, `--image2d-test` all PASS.

All launcher runs use `--game --project <repo>/tests/fixtures/2d-suite-baseline`; the `engine =` line the launcher adds
to its `project.tallow` was reverted.

Packed and exported playback is covered in [editor.md](editor.md). Not covered here: AOT scripts, Windows, windowed rendering of an
animated sprite, and a 3D `Animator` test (the only 3D change moves condition evaluation into
`AnimatorController.Condition.Holds`, and there is no headless 3D animator gate).

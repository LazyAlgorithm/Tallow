# D11a (part 1): 2D skeletal animation

Keyframed motions for the [D11 rigs](../d11/runtime.md), played by the D10 `Animator2D`. The rig and animation editor
is not part of this slice (see Limits). Its headless motion editing model followed: [editor.md](editor.md).

## The motion asset

`Motions/walk.tmotion2d` is strict, versioned text; `Engine/src/Sprites/Motion2D.bf` compiles it and writes the cooked
`.tmotion2dc` (magic `TMO2`, CRC32). Tracks name bones, constraints and slots, so one motion can drive any rig that has
the names; a name the rig lacks does nothing.

```
tmotion2d 1 0
loop loop                       once | loop | pingpong
length 1                        seconds, 0.001 to 3600
bone "upper" rotation           key <time> <degrees>
key 0 0 bezier 0.4 0 0.6 1
key 0.5 90
key 1 0
bone "root" position            key <time> <x> <y>        (also: scale <x> <y>)
key 0 0 0 stepped
key 0.5 10 20
weight "arm"                    key <time> <0..1>
key 0 0
target "arm"                    key <time> <x> <y>        (an IK constraint's point, rig units)
key 0 100 0
slot "mouth"                    key <time> "<attachment>"  ("" hides)
key 0 "closed"
order                           key <time> ["<slot>" <index>]...   (no moves: setup order)
key 0.5 "hand" 3
event 0.5 "step" 1              time, name, value
```

- Values replace the setup pose; a channel the motion lacks keeps it.
- A key's curve leads to the next key: linear (default), `stepped`, or `bezier x1 y1 x2 y2`, an easing curve from
  (0, 0) to (1, 1) with `x1`, `x2` in 0..1 (solved by 24 bisection steps). Attachment and order keys are discrete.
- The first key holds before its time, the last after its own. Rotation interpolates the written numbers, so 0 to 720
  turns twice.
- Key times rise within a track and lie in the motion. Limits: 1024 tracks, 4096 keys per track, 65536 in all, 256
  events, 256 moves per order key.
- Loading takes the cooked file when it matches the source or stands alone (loose or packed), else compiles the
  source. The export step is `--cook-motions2d`; the pack carries both.

## Playback

A motion is an `Animator2D` clip: list it in `clips` (named by its file name) and use it from `Play`, `CrossFade` or a
`.tcontroller` Base Layer state, like a frame clip. The object needs a `Skeleton2D`; no `SpriteRenderer` is required.
Speed, update mode, parameters, transitions, exit time, `Seek` and `NormalizedTime` behave as in D10.

- `CurrentFrame` and `AnimationEvent.Frame` are -1.
- Events fire once per time reached, the same however the time is divided into updates. Ping-pong passes inner events
  again on the way back. An event at time 0 fires at the start and again each time a repeating motion returns there. A
  controller transition at an exit time takes over before the next pass's time 0 event. One advance longer than 64
  passes skips whole passes and their events.
- **Fades.** A `CrossFade` (direct or by controller) or a transition between motions blends poses over its duration:
  positions, scales and weights linearly, rotations the shortest way. Direct `Play` switches at once. The motion fading
  out keeps playing and fires no events. A fade interrupted by another starts from the motions it was going to.
- **Blend trees.** Every motion of the tree with weight plays at the same point of its pass and the poses mix by
  weight. The heaviest one gives events and `CurrentClip`. With three or more motions the mix is applied in tree order.
- A motion lacking a channel contributes the setup pose to a mix. An IK point keyed on one side only is taken from the
  side with at least half the weight.
- Attachments and draw order cannot mix: they come from the heaviest motion, and during a fade from the old side until
  it is half done.
- Frame and skeletal clips can share one animator. Nothing blends between the two kinds. Leaving for a frame clip
  clears the skeleton's animation; leaving for a motion leaves the sprite renderer as it is. Stopping gives the
  skeleton its unanimated pose back.

State lives in the component runtimes (`Animator2DState`, `Skeleton2DState`); scenes store only settings.
`Skeleton2D.Evaluate` applies, in order: setup pose, animation, script changes, constraints.

## C# posing

`Skeleton2D` gains `SetBonePosition` / `Rotation` / `Scale`, `ResetBone`, `SetIKTarget`, `ClearIKTarget`,
`SetConstraintWeight`, `ResetPose`, `SetAttachment`, `ResetAttachment`, `MoveSlot`, `ResetDrawOrder`,
`TryGetBonePosition`, `TryGetBoneWorldPosition` and `WorldToRig` (`Engine/src/Scripting/CSharpSkeleton2DApi.bf`).
Script changes override the animation until reset; `ResetPose` keeps the animation. Events arrive at
`Script.OnAnimationEvent`, as for frame clips.

## Limits

Left for D11a:

- No rig or animation editor window: timeline, curve view, onion skin drawing, Scene-view bone picking and gizmos.
  Rigs ([rig-editor.md](rig-editor.md)) and motions ([editor.md](editor.md)) are edited by script or by hand. The 2D
  Animation editor's controller preview plays a motion's states and events but shows no pose.
- CPU against GPU skinning is not evaluated, and nothing is measured. Skinning stays on the CPU, and poses are sampled
  and skinned again for every camera that gathers the object.
- Deformation quality is not assessed (linear blend skinning narrows strongly bent joints).

Not planned in this slice: additive motions, layers and masks, root motion.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- `./build.sh --config Debug --jobs 8` passed; the player workspace and the managed API, runtime and build tool
  projects built; `tools/gen_csharp_components.py <catalog> --check` matches.
- `--headless --motion2d-test`: `D11a motion2d 103 checks RESULT PASS`. Covers format refusals, cooked determinism,
  every changed byte and truncation, loose, cooked and mounted-pack loading, curve samples, event sequences under four
  update sizes, fades, blend trees, script overrides, controller playback under four frame rates, fixed update and
  stop.
- Baseline fixture, `--scene Scenes/Skeleton2DPosing.tscene --headless --frames 900`: `D11a managed RESULT PASS`
  (events and every C# posing call). The Linux export of the fixture cooked its motion and the exported player passed
  the same scene and `Animator2DEvents.tscene` from the pack.
- Unchanged: D1 `--frames 9000` PASS (y=0.4800), `Animator2DEvents.tscene`, `Callbacks2D.tscene`, `--skeleton2d-test`
  (210), `--animator2d-test` (83), `--animation2d-editor-test` (132), `--render2d-test`, `--sprite-asset-test`,
  `--sprite-atlas-test`, `--sprite-reference-test`, `--sprite-editor-test`, `--tilemap-test`, `--tileset-test`,
  `--tilemap-editor-test`, `--image2d-test`.

Not covered: Windows, macOS, mobile and web, AOT, a rendered capture of an animated skeleton, and the Animator
window's clip picker at run time.

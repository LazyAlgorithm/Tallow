# D11a (part 4): the 2D rig and animation window

The editor window over the two headless sessions ([rig-editor.md](rig-editor.md), [editor.md](editor.md)). Opened from
the Project panel (double-click a `.trig2d` or `.tmotion2d`; Create > 2D Rig or 2D Motion) or Window > 2D Rig &
Animation.

- `Editor/src/Tools/Skeleton2DEditorWindow.bf`: the tab, files, modes, stage, tools, shortcuts, controller preview pose.
- `Editor/src/Tools/Skeleton2DRigPanels.bf`: the inspectors.
- `Editor/src/Tools/Skeleton2DRigTools.bf`: the Picture tool, the weight brush, the bone and slot lists.
- `Editor/src/Tools/Skeleton2DTimeline.bf`: transport, key rows, curves, events.
- `Editor/src/Tools/Skeleton2DSceneTools.bf`: bones and IK points in the Scene view.

## What it does

- **Layout.** Bones, slots and constraints on the left, the posed rig in the middle (wheel zooms, middle or right button
  pans; it stays fitted until moved by hand), the picked item's settings on the right, and the timeline below in pose and
  animation modes. File, Edit and View menus; unsaved changes are asked about before another file replaces them.
- **Rig mode.** Rotate, move, tip, draw-bone, picture, vertex and weight tools. Drop a picture on the stage to hang it on
  the picked bone, then move, turn or size it by its handles. Drag a bone row onto another to reparent it, or a slot row
  to change what is in front. Add IK makes the target at the bone's tip without moving the pose. The vertex tool
  box-selects; the weight brush paints the picked bone's pull (Ctrl subtracts, Shift smooths, Alt-click picks a bone). With inspectors for bones, slots, attachments, meshes
  and weights, skins, constraints and the rig.
- **Pose and animation mode** pose the rig as it is being edited, saved or not. Bones and IK points are dragged on the stage;
  Key Pose (K; with nothing changed it keys the picked bone, or the IK target that bends it), Reset Pose, Copy Pose, Paste Pose and Paste to Chosen Bones are in the inspector.
- **Timeline.** Play, pause, rewind, time, length, loop mode, preview loop and speed, and whole-frame snapping. Click,
  Ctrl-click or box-select keys, drag them to shift (Alt copies), double-click to add one, and use the context menu for curves, copy, cut, paste, delete and
  removing a track. "all keys" moves every key at that time; events drag too; Ctrl+wheel zooms. The side panel edits the curve (bezier handles), the value and the events.
- **Onion skin** draws earlier poses blue and later ones orange.
- **Undo.** Ctrl+Z and Ctrl+Y act on the rig in rig mode and on the motion otherwise. A drag is one step
  (`BeginGesture`/`EndGesture` on both sessions; a rig command inside a gesture applies to the document the gesture
  started with).
- **Scene view.** While the tab is open, the selected `Skeleton2D`'s bones and IK points are drawn over the picture and
  can be picked. In pose and animation mode an object using the posed rig shows the tab's pose, and dragging poses or
  keys it. The pose is runtime state only: nothing in the scene changes, and it is dropped when the tab closes, the
  selection changes or Play starts. The overlay is drawn by the editor because sprites are drawn after gizmo line
  batches.
- **Project panel.** `.trig2d` and `.tmotion2d` are badged, created and opened.
- **Controller preview** (2D Animation tab) takes a rig and skin, accepts `.tmotion2d` clips and draws the pose the
  states, fades and blend trees make (`Animator2DPreview.SkeletalPose`, using the runtime's layer blending).

## Command line

```sh
TALLOW_ROOT=<repo> <launcher> --editor --project <folder> --skel2d <.trig2d> [--skel2d-motion <.tmotion2d>]
  [--skel2d-mode rig|pose|animate] [--skel2d-bone <name>] [--skel2d-time <s>] [--skel2d-select <s>]
  [--skel2d-onion <before,after>] [--skel2d-scene] --frames 200 --screenshot <file>
... --animation2d-preview <.tmotion2d> --animation2d-rig <.trig2d>
```

## Captures

Taken on a copy of `tests/fixtures/2d-skeleton`, with the motion the script below writes through
`<launcher> --game --project <copy> --headless --motion2d-script <file>` (the copy needs a `src/Clips` folder):

```
rig "Rigs/hero.trig2d"
new "Clips/wave.tmotion2d" 1.2 loop
mode animate
bone "torso" rotation 90
target "arm" 100 220
key position "root"
scrub 0.6
bone "torso" rotation 72
target "arm" -40 250
scrub 1.2
bone "torso" rotation 90
target "arm" 100 220
select 0 rotation "torso"
curve bezier 0.4 0 0.6 1
select 0.6 rotation "torso"
curve bezier 0.4 0 0.6 1
select 0 target "arm"
curve bezier 0.25 0.1 0.75 0.9
event 0.3 "step" 1
event 0.9 "step" 2
save
```

| File | Switches |
|---|---|
| [editor-rig.png](editor-rig.png) | `--skel2d Rigs/hero.trig2d --skel2d-mode rig --skel2d-bone upper` |
| [editor-animate.png](editor-animate.png) | `--skel2d Rigs/hero.trig2d --skel2d-motion Clips/wave.tmotion2d --skel2d-bone torso --skel2d-time 0.3 --skel2d-select 0.6 --skel2d-onion 2,2` |
| [editor-scene.png](editor-scene.png) | `--skel2d Rigs/hero.trig2d --skel2d-motion Clips/wave.tmotion2d --skel2d-mode animate --skel2d-bone upper --skel2d-time 0.6 --select Hero --scene-view front,ortho --skel2d-scene` |
| [editor-preview.png](editor-preview.png) | `--animation2d-preview Clips/wave.tmotion2d --animation2d-rig Rigs/hero.trig2d` |

## Limits

- Pointer interaction (stage, timeline, curve and Scene-view dragging, menus, dialogs) is not exercised by any
  automated check. The gates cover the session commands the widgets call. On 2026-12-25 a scripted pointer drove
  drawing and reparenting bones, dropping and sizing pictures, weights, vertices, IK, keys and the New Motion dialog.
- The captures predate the 2026-12-25 tools.
- The controller preview is fitted to the setup pose, so a motion reaching far past it can leave the view.
- CPU against GPU skinning is not measured and deformation quality is not assessed.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- `./build.sh --config Debug --jobs 8` and the Player workspace build passed.
- `--motion2d-editor-test` (269) and `--rig2d-editor-test` (371), each with new gesture checks, and unchanged
  `--motion2d-test` (103), `--skeleton2d-test` (210), `--animator2d-test` (83), `--animation2d-editor-test` (132):
  `RESULT PASS`.
- `Scenes/Skeleton2DPosing.tscene` on a copy of the baseline fixture, 900 headless frames: `D11a managed RESULT PASS`.
- The four captures above, with no errors in their logs.

Not covered: Windows and other targets, AOT.

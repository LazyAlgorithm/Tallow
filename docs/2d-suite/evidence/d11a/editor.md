# D11a (part 2): the headless 2D motion editor

The editing model behind the 2D skeletal animation editor, driven by scripts and checked headless. There is **no
editor window yet**, and rigs are still written by hand (see Limits). The motion format and playback are described in
[animation.md](animation.md).

- `Engine/src/Sprites/Motion2DEditor.bf`: `Motion2DEditorSession`, one rig and one `.tmotion2d`.
- `Engine/src/Sprites/Motion2DEditorScript.bf`: the commands as text.

```sh
<launcher> --game --project <folder> --headless --motion2d-script <file>
<launcher> --headless --motion2d-editor-test
```

## Model

- **Rig.** The session loads its own copy of a `.trig2d` and shows one skin. A pose is resolved in `Skeleton2D`'s
  order: setup, motion, unkeyed changes, draw order, constraints.
- **Pose mode** (the start). Changes are held over the motion, survive scrubbing, are not saved and are not undo steps.
  `key` keys all of them at the playhead as one step; `key <channel>` keys what one channel shows; `reset` drops them.
  `play` and animation mode are refused while any are held. `open`, `new`, `close` and `rig` drop them.
- **Animation mode.** Every change is keyed at the playhead, one undo step each.
- **Keys** are identified by track and time; times within 0.5 ms are the same key. A new key placed after a stepped key
  steps too, otherwise it is linear. A new draw order key keeps the moves in effect there.
- **Safety.** Every motion change is validated as the runtime validates it; a refused command changes nothing. Undo
  keeps up to 64 whole-motion snapshots (32 MB). `new` refuses an existing file and nothing is written before `save`.
  `save` writes the canonical text, so comments in a hand-written file are lost.
- **Viewport primitives.** `PickBone` (nearest bone segment), `AimBone` (turn a bone's +X to a point, by the nearest
  turn) and `MoveBone` (drag its origin), all in rig units and in the parent's solved space. An IK or transform
  constraint at weight above 0 still overrides what is dragged.
- **Preview.** Plays from the playhead with a speed and an optional loop mode that leaves the motion's own alone, and
  logs events as the runtime fires them.
- **Onion skin.** 0 to 8 poses on each side at a time step, farthest first. A repeating motion wraps and ping-pong
  turns at the ends; a one-shot motion has none outside it. Ghosts show the motion without held changes.

## Commands

One a line; `#` starts a comment line; names and paths are quoted, paths relative to the project's source folder; times
are seconds, angles degrees, points rig units. `<channel> ["name"]` is `position|rotation|scale "bone"`,
`weight|target "constraint"`, `slot "slot"` or `order` (no name). The first failing command stops the script; a script
ending with unsaved or unkeyed changes fails.

```
rig "<.trig2d>" ["<skin>"]          skin "<skin>"                 "" is the default skin
new "<.tmotion2d>" [length] [once|loop|pingpong]                  defaults 1, loop
open "<.tmotion2d>"    save    close    undo    redo
loop once|loop|pingpong             length <s>                    refused if keys or events would fall outside
mode pose|animate
bone "<bone>" position|scale <x> <y>          bone "<bone>" rotation <degrees>
aim "<bone>" <x> <y>   move-bone "<bone>" <x> <y>                 pick <x> <y> [radius]
target "<ik>" <x> <y>  weight "<constraint>" <0..1>
slot "<slot>" "<attachment>"        ""  hides                     order "<slot>" <index>
key [<channel> ["name"]]            reset ["<bone>"]
select <time> <channel> ["name"]    select-add ...    select-range <from> <to>    select-all    select-none
copy    cut    paste <time>         shift <seconds>    delete     remove-track <channel> ["name"]
curve linear|stepped|bezier <x1> <y1> <x2> <y2>                   the selected keys' curve to the next key
value <x> [y]                       the selected keys' value
sample <channel> "name" <from> <to> <count>                       prints a curve
copy-pose    paste-pose ["<bone>"...]                             bone transforms; all bones when none named
event <time> "<name>" [value]       event-set <index> <time> "<name>" <value>     event-remove <index>
scrub <time>    play    pause    rewind    advance <s>    speed <x>    preview-loop once|loop|pingpong|motion
onion <before> <after> [step]       ghosts
show    list    events    pose [<time>]                           with a time: the motion alone
```

- Paste puts the earliest copied key at the time and replaces keys it lands on; it is refused if any key would fall
  outside the motion. Copied keys can be pasted into another motion. `shift` moves the selection the same way.
- `paste-pose` changes only channels that differ from what is shown: keys in animation mode, held changes in pose mode.

## Limits

Left for D11a, split in the plan:

- Rig authoring: creating and editing bones, slots, skins, meshes, weights and constraints, and saving `.trig2d`.
- The editor window: timeline, curve view, onion skin drawing, Scene-view picking and gizmos over these primitives,
  Project panel entries, the skeletal pose in the controller preview, and captures.
- CPU against GPU skinning measurements, deformation quality and a rendered capture of an animated skeleton.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- BeefBuild `-config=Debug -platform=Linux64` passed.
- `--headless --motion2d-editor-test`: `D11a motion editor 266 checks RESULT PASS`. Covers file refusals, both modes,
  aiming, dragging and picking, key selection, copy, paste, shift and curves, pose copy, events and settings, bounded
  undo, preview events under two update sizes, onion skin times in three loop modes, scripts, and saved files loading
  and cooking.
- A script on a copy of the baseline fixture authored a wave on `Rigs/arm.trig2d`, saved it, and previewed
  `Clips/raise.tmotion2d` with its two events.
- Unchanged: `--motion2d-test` (103), `--skeleton2d-test` (210), `--animator2d-test` (83),
  `--animation2d-editor-test` (132). The runtime was not modified (only the two command-line flags were added), so the
  other D11a gates and fixture scenes were not rerun.

Not covered: Windows and other targets, AOT.

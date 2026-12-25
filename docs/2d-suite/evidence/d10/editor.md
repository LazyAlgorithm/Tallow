# D10: the 2D Animation editor

Sources: `Engine/src/Sprites/Animation2DEditor.bf` (`Animation2DEditorSession`), `Animator2DPreview.bf`,
`Animation2DEditorScript.bf`, gate `Animation2DEditorTest.bf`, window
`Editor/src/Tools/Animation2DEditorWindow.bf`. File format and playback rules: [runtime.md](runtime.md).

## Opening

- Window > 2D Animation.
- Project panel: double-click a `.tanim2d`, or Create > 2D Animation Clip. A new clip is written on its first save and
  needs at least one frame.
- In the 3D Animator window, a state's or blend motion's Clip list also offers the project's `.tanim2d` files and the
  names in the selected object's `Animator2D` clip list.

## Clip view

![Clip view](editor-clip.png)

- Pictures (left): choose a sheet or picture (or click one in the Project panel). Click regions to pick them (Ctrl and
  Shift extend), then Add; or drag them onto the timeline. Replace swaps the picked frame's picture. A picture from a
  numbered run (`run_01.png` ...) can add the whole run.
- Preview (middle): every frame is drawn at one scale around its pivot. Drag the cross to move the pivot. The wheel
  zooms about the pointer, middle-drag pans, Fit resets, Onion shows the frames before and after.
- Timeline: a filmstrip sized by duration. Drag frames to reorder them, drag a frame's right edge for its duration,
  Ctrl- or Shift-click for several (duration, pivot, copy and delete then act on all of them). Drag the ruler to scrub;
  Ctrl+wheel zooms. Scrubbing fires no events. Keys are in the [guide](../../guide.md#2d-animation-keys).
- Properties (right): loop mode (once, loop, ping-pong); time all frames from a frame rate; default duration for new
  frames; the picked frame's duration (or copy it to all), pivot (type it, drag the cross, or use Middle or Bottom), use for all, clear; events (name and number). Unresolved references and other problems
  are listed, as are the events the preview played.

## Controller Preview view

![Controller preview](editor-preview.png)

Runs the runtime `Animator2D` state machine on typed settings, with no scene object and without entering play mode:
controller (optional), clip list and default clip, or "From selected object". Set parameters and triggers, jump to a
Base Layer state with a fade (without a controller: play a clip), pause, step 1/60 s, change speed, seek. It shows the
state, clip, frame, times, blend weights, the transitions leaving the state with whether their conditions hold, and the
events fired. It reads saved clip files: save the open clip first.

## Saving and undo

- Nothing is written until Save (Ctrl+S). Saving is atomic and deterministic.
- Every edit is one undo step (Ctrl+Z, Ctrl+Y; 64 steps, 32 MiB of snapshots), including down to an empty clip.
- Opening, creating or closing with unsaved changes asks to save, discard or cancel.

## Headless commands

`TallowLauncher --game --project <folder> --headless --animation2d-script <file>` runs one command per line. Names and
paths are quoted and project-relative, frames and events count from 0, `#` starts a comment. The first failing command
stops the run, and a run that ends with unsaved changes fails.

| Command | Effect |
| --- | --- |
| `new "c.tanim2d"`, `open "c.tanim2d"`, `save`, `close`, `undo`, `redo` | clip file |
| `add-image "picture" [at N]` | picture frame |
| `add-region "sheet" <id\|"name"> [at N]`, `add-sheet "sheet" ["animation"]` | region frames |
| `set-image N "picture"`, `set-region N "sheet" <id\|"name">` | replace a frame's source |
| `move A B`, `remove N`, `duplicate N`, `select N` | frames |
| `duration N\|all seconds`, `frame-rate fps`, `default-duration seconds` | timing |
| `loop once\|loop\|pingpong` | loop mode |
| `pivot N\|all x y`, `pivot N\|all none`, `pivot-at N x y` | pivot (normalized, or texels from bottom left) |
| `event N "name" [value]`, `event-set N E "name" value`, `event-remove N E` | events |
| `play`, `rewind`, `advance seconds`, `scrub seconds`, `step n`, `speed s`, `show`, `events` | clip preview |
| `list`, `diagnose` | print the clip or its problems |
| `controller "c.tcontroller" "clips" ["default"]` | start the controller preview (`""`: no controller) |
| `param "name" value`, `state "name" [fade]` | drive it |
| `controller-update seconds [count]`, `controller-speed s`, `controller-seek n`, `controller-show` | run and read it |

Editor launch options for captures: `--animation2d-editor <.tanim2d>` with `--animation2d-editor-select <frame>`, or
`--animation2d-preview "<clips>"` with `--animation2d-controller <.tcontroller>`.

## Limits

- The window's widgets and mouse handling have no automated test; the gate drives the session and preview they call.
- One clip at a time.
- The controller is edited in the Animator window; the preview here only runs it. Base Layer only, no frame blending
  (see [runtime.md](runtime.md)).
- Quitting the editor does not ask about unsaved clip changes (nor does the Sprite Editor).
- Seen in an exported rendered run: a whole picture whose opaque texels touch one edge can show a faint line along the
  opposite edge, apparently from texture wrapping. Leave a transparent margin.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- `./build.sh --config Debug --jobs 8` and the Player build passed; `tools/gen_csharp_components.py` on a freshly
  written catalog with `--check` matches.
- `--headless --animation2d-editor-test`: `D10 animation2d editor 132 checks RESULT PASS`.
- Regressions: `--animator2d-test` (83), `--render2d-test`, `--sprite-asset-test`, `--sprite-atlas-test`,
  `--sprite-reference-test`, `--sprite-editor-test`, `--tilemap-test`, `--tileset-test`, `--tilemap-editor-test`,
  `--image2d-test`, `Animator2DEvents.tscene` (`D10 managed RESULT PASS`), `Callbacks2D.tscene`
  (`D3c managed RESULT PASS`) and the D1 `--frames 9000` run (y=0.4800): PASS.
- Exported playback: the baseline fixture exported for Linux (no loose `.tanim2d` or picture files) ran
  `--scene Scenes/Animator2DEvents.tscene --headless --frames 900`: `D10 managed RESULT PASS`; its D1 run also passed.
- A second export, of a temporary copy of that fixture with picture clips, a blend-tree controller and an orthographic
  scene (not committed), passed a script probe of the state and clip headless, and its `--screenshot` run showed the
  packed picture standing on its per-frame pivot: `exported-playback.png`.
- `editor-clip.png` and `editor-preview.png` are editor captures (Vulkan) of the same temporary clips.

Not covered: AOT scripts, Windows, other export targets, and the Animator window's extended clip list (compiled only).

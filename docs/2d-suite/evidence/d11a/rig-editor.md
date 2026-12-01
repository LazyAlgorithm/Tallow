# D11a (part 3): headless 2D rig authoring

The editing model behind 2D rig authoring, driven by scripts and checked headless. There is **no editor window yet**.
The `.trig2d` format is described in [../d11/runtime.md](../d11/runtime.md).

- `Engine/src/Sprites/Rig2DDocument.bf`: `Rig2DDocument`, a `.trig2d` as editable records.
- `Engine/src/Sprites/Rig2DEditor.bf`: `Rig2DEditorSession`, one rig, its commands and undo.
- `Engine/src/Sprites/Rig2DEditorScript.bf`: the commands as text.

```sh
<launcher> --game --project <folder> --headless --rig2d-script <file>
<launcher> --headless --rig2d-editor-test
```

## Model

- **Source.** The `.trig2d` stays format 1.0. The document keeps what cooking loses: region records, rig-space mesh
  vertices, weights as written, and names. The format has no comments, so saving rewrites a hand-written file in the
  canonical order and spelling: only line layout and number spelling change. The cooked data is the same.
- **Safety.** Every change is one undo step, checked by compiling the result with `Rig2D.Compile`, the runtime's own
  validation; a refused command changes nothing, and a command that changes nothing leaves no step. Messages from that
  check cite lines of the canonical text (`list`). Undo keeps up to 64 whole-source snapshots (64 MB). `new` refuses
  an existing file, nothing is written before `save`, and unsaved changes guard `new`, `open` and `close`.
- **A new rig** has a bone `root`, an empty `default` skin and 100 pixels per unit.
- **Setup bone changes** (place, rotation, scale, aim, drag, reparent) carry the mesh vertices of every skin that are
  weighted to bones that moved (a weightless vertex counts as its slot's bone), blending where each bone takes it;
  results are rounded to 0.0001 rig units. With `follow off` the vertices stay and are bound to the new bones.
  Regions live in their slot bone's space and always move with it. A bone's length moves nothing. Removing a bone or
  changing a slot's bone does not move vertices.
- **Reparenting** keeps the bone's place in the rig by default (new local numbers, a mirrored X kept); it is refused
  when that needs shear. `local` keeps the numbers instead. A bone cannot hang from itself or from one below it.
- **Renaming** a bone, slot or constraint updates every reference inside the rig. An attachment rename affects the
  edited skin; the slot's setup attachment follows when no skin keeps the old name.
- **Removing.** A bone must have no children, slots or constraints; its vertex weights go, the others sharing them, and
  a vertex left with none follows its slot's bone. Removing a slot removes its attachments in every skin. The default
  skin cannot be removed or renamed. A slot whose setup attachment no skin provides any more shows none.
- **Skins.** Attachment, vertex and weight commands act on the edited skin only, without falling back to the default.
- **Meshes.** `grid` and `to-mesh` build 1 to 63 columns and rows over a region's rectangle, vertices from the bottom
  left row by row. Weights are normalized when set. `weight` gives one bone a share and scales the others into the
  rest. `auto-weights` weights by distance to each named bone's setup segment, `1 / (d^2 + 1)^2`, keeping up to 4
  shares of at least 1%. It does not follow the mesh's shape, so check bones that pass near each other.
- **Viewport primitives.** `PickBone` (nearest bone segment in the setup pose without constraints), `PickVertex`,
  `MoveBone`, `AimBone`, `SetBoneTip` and `DrawBone`, all in rig units.

## Commands

One a line; `#` starts a comment line; names and paths are quoted, paths relative to the project's source folder;
angles are degrees, points rig units. The first failing command stops the script; a script ending with unsaved changes
fails. `region`, `ik`, `transform` and `limit` are the `.trig2d` lines themselves and add, or replace in place.

```
new "<.trig2d>"    open "<.trig2d>"    save    close    undo    redo    ppu <n>
skin "<skin>"                      the edited skin; "" is the default          follow on|off

add-bone "<bone>" "<parent>" [x y [rotation [length]]]        "" as parent makes a root; local numbers
draw-bone "<bone>" "<parent>" <x1> <y1> <x2> <y2>             from one rig point to another
bone "<bone>" position <x> <y> | rotation <d> | scale <x> <y> | length <l>
move-bone "<bone>" <x> <y>      aim "<bone>" <x> <y>      tip "<bone>" <x> <y>      pick <x> <y> [radius]
parent "<bone>" "<parent>" [world|local]

add-slot "<slot>" "<bone>" ["<attachment>"]          the attachment must exist in some skin
slot "<slot>" bone "<bone>" | attachment "<name>" | color <r> <g> <b> <a>
order "<slot>" <index>
add-skin "<skin>" ["<copy from>"]

region "<slot>" "<name>" "<picture>" uv u0 v0 u1 v1 at x y rotation size w h pivot x y
region-set "<slot>" "<name>" at x y rotation | size w h | pivot x y | uv u0 v0 u1 v1
picture "<slot>" "<name>" "<path>"                              "" draws plain white
grid "<slot>" "<name>" "<picture>" <columns> <rows> uv .. at .. size .. pivot ..
to-mesh "<slot>" "<name>" [<columns> <rows>]

add-vertex "<slot>" "<name>" <x> <y> <u> <v> ["<bone>" <weight>]...
vertex "<slot>" "<name>" <i> position <x> <y> | uv <u> <v>
remove-vertex "<slot>" "<name>" <i>                             its triangles go; later vertices renumber
add-tri | remove-tri "<slot>" "<name>" <a> <b> <c>
weights "<slot>" "<name>" <i|all> ["<bone>" <weight>]...        none: follow the slot's bone
weight "<slot>" "<name>" <i> "<bone>" <0..1>
auto-weights "<slot>" "<name>" "<bone>"...
pick-vertex "<slot>" "<name>" <x> <y> [radius]

ik "<name>" target "<bone>" mix m bend b bones "<bone>" ["<child>"]
transform "<name>" bone "<bone>" target "<bone>" mix r t s offset rotation x y
limit "<name>" bone "<bone>" range min max
constraint-order "<name>" <index>

rename bone|slot|skin|constraint "<old>" "<new>"    rename attachment "<slot>" "<old>" "<new>"
remove bone|slot|skin|constraint "<name>"           remove attachment "<slot>" "<name>"

show    list                        the summary; the source lines
pose [solved|setup]                 bones: local numbers, origin and tip
skinned "<slot>" ["<attachment>"]   posed vertices after constraints, edited skin else default
```

Example:

```
new "Rigs/leg.trig2d"
draw-bone "thigh" "root" 0 0 0 -50
draw-bone "shin" "thigh" 0 -50 0 -100
add-slot "leg" "thigh"
grid "leg" "leg" "Sprites/leg.png" 1 8 uv 0 0 1 1 at 50 0 0 size 100 20 pivot 0.5 0.5
slot "leg" attachment "leg"
auto-weights "leg" "leg" "thigh" "shin"
save
```

## Limits

- Renames and removals do not update what refers to the rig by name from outside it: `.tmotion2d` tracks, scene
  components and C# code.
- No polygon triangulation, outline tracing or weight brushes; triangles are added one by one or come from a grid.
- Vertices are not retargeted when a picture changes. Meshes cannot be turned back into regions except by undo.

Left for D11a, split in the plan: the editor window over this session and the motion editor session, and CPU against
GPU skinning measurements, deformation quality and a rendered capture of an animated skeleton.

## Verification (2026-11-30, Linux x64 Debug, JIT)

- BeefBuild `-config=Debug -platform=Linux64` passed.
- `--headless --rig2d-editor-test`: `D11a rig editor 368 checks RESULT PASS`. Covers cooked-byte round trips, file
  refusals and guards, a rig built from commands with known positions and IK reach, mesh following, reparenting,
  renames and removals, slots, skins, regions, grids, vertices, triangles, weights, constraints, bounded undo,
  refused commands, scripts, and saved files loading, cooking and opening in the motion editor.
- A script on a copy of the baseline fixture added a weighted grid mesh and a skin to `Rigs/arm.trig2d` and saved it;
  `--motion2d-script` then opened and posed it. A script naming an unknown bone failed with its line.
- Unchanged: `--motion2d-editor-test` (266; bone picking now lives in `Rig2DPose.NearestBone`), `--motion2d-test`
  (103), `--skeleton2d-test` (210), `--animator2d-test` (83), `--animation2d-editor-test` (132). The runtime format and
  loading were not modified, so fixture scenes were not rerun.

Not covered: Windows and other targets, AOT, a rendered view of an authored rig.

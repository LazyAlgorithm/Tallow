# Changelog

Notable changes to Tallow.

## Unreleased

### Since v0.6.0

- **Particle effects**: a new particle system. An effect is a `.tparticles` file with up to 16 emitters, made in the
  **Particles** window with a live preview, curves, colours over life, bursts and undo. **GameObject > Effects** adds fire,
  smoke, an explosion, sparks, rain, snow, magic or dust. Particles can be textured and animated, glow, take the scene's
  light, fade softly where they meet surfaces, leave trails, collide, be carried by wind and set off other emitters. Large
  numbers run on the graphics card. In C#, `ParticleSystem.PlayAt("Effects/Boom.tparticles", position)` plays one anywhere.
  Particle Systems made before keep working as they were.
- **Stepping** at a breakpoint: over (F10), into (F11), also into other scripts, and out (Shift+F11). In a graph, from node
  to node. A property with a breakpoint in it no longer stops while its value is being shown.
- **Voice tapes record the game's sounds too**: Audio Sources with Spatial on and `Audio.PlayOneShot` at a place, as loud as
  they are at the recorder. They are kept by name, so they add next to nothing to what is sent. This works without voice
  chat, and without a session. `VoiceRecorder.Start(..., sounds: false)` records voices only.
- **Linked prefabs**: **Reset to Prefab** in the Hierarchy undoes what was changed on a placed prefab. **Link to Prefab**
  links objects placed in earlier versions, or any copy, without changing them: what differs is kept as changed. The distant
  stand-ins of streamed cells are made again when a prefab in them changes.
- **What was changed is marked in the Inspector**, with a button that puts one value back: on a placed prefab, what differs
  from it (#54), and in Scene Settings, what differs from a new scene's (#55).
- **Prefabs in the Hierarchy** have their own icon and colour. The objects that belong to one are tinted, a prefab that came
  with another has the icon too, and a `+` marks what was added in this scene (#53).
- **Graphs**: nodes follow a data type's fields as soon as its script compiles (#50), double-clicking a data type's node
  opens its script (#49), **Show in Project** finds the graph's file (#51), and undo keeps everything that was selected
  selected (#52).
- **Undo** in Scene Settings puts back settings that were at a new scene's value (#46).
- **Ambient Sky, Ambient Ground and Fog Color** can be picked while Day / Night's Auto Colours is on: picking one turns Auto
  Colours off (#47).
- **The editor rests** while another program is in use or it is minimized, with nothing playing or loading (#48).
- **Road Network** is in the GameObject menu once, not twice. While a road is drawn the Scene view has **End Road** (or Enter
  or Escape) and **New Road**, which starts the next one in the same network.
- **2D animation preview**: playing another clip without a controller no longer closes the editor.
- **Lockstep**: a player who has just joined is no longer reported as out of sync while the other players' controls are still on
  their way.
- **Volumetric fog**: no light specks along the edge of a near object in front of a far, foggy one.

### Editor

- **Linked prefabs**: an object placed from a prefab now follows it. Change the prefab, and every scene, streamed cell and
  prefab that uses it changes too. What you changed on a placed object stays, as do its name and place. Right-click it in
  the Hierarchy to open its prefab or unlink it. An object saved as a prefab is linked to it; copies placed in earlier
  versions stay as they are (#26).
- **Play with up to four players** (the button beside Step): the editor hosts, and the game opens in a window of its own
  for each other player, joined by the scene's Network Session. The windows close on Stop. Play saves the scene first (#24).
- **Breakpoints in scripts and graphs**: click beside a line number, or select a node and press Breakpoint (F9 in both). Play
  waits there and the editor shows the variables, arguments, members and callers; in a script, point at a name to see its
  value. Continue with F5. One added during Play is compiled in. Exported games never have them (#37).
- **Graphs: undo and redo** (Ctrl+Z, Ctrl+Y) with the graph in front (#42), and **several nodes at once**: drag a box or
  Ctrl+click, then move or delete them, or put a comment around them (#43).
- **Hierarchy: several objects at once** with Shift and Ctrl+click, to move, duplicate or delete them (#25). A folded
  parent is outlined while something selected is inside it (#22).
- Right-click the name of a scene setting to reset only that setting (#33).
- Open scripts and the open graph come back when you reopen the project (#45).
- Completion works in the braces of `$"{...}"` strings (#28).
- A button on a script component opens its script, or the graph it was made from (#21).
- A new folder in the Project window can be a path, such as `Art/Props`, which makes both (#27).
- The Start Scene is chosen from a list of the project's scenes (#30), and the Console can clear itself on Play (#29).

### C#

- **Voice tapes**: `VoiceRecorder` records what players say near a point or an object, each voice as loud as it is there, and
  `VoiceTape` plays it back in the world. The server keeps the recording and sends players only the next few seconds.
  `BufferRange` and `BufferOffset` decide who is sent it, apart from `AudibleRange`, and `Buffer()` sends the beginning
  before it plays. Recordings are plain bytes to save where you like. It records voice chat, not other sounds (#31).
- `NavigationAgent.GetPath()`: the corners of the path an agent is following (#23).
- `Scene.Environment.IsStreamed` and `StreamingCellSize` (#34).
- `WorldStreaming.CellsStreamedIn`, `CellsStreamedOut` and, on the server, `CellRelevanceChanged` for each client (#36).
  **Stream Empty Cells** in World Streaming also reports cells with nothing in them.

### Fixes

- A Network Session in a streamed world stays loaded. It used to go with its cell, which ended the session for everyone.
- Objects no longer get white dots along their edges against the sky with volumetric fog on (#38).
- Graphs: no crash after a data type used in an open graph changes (#39), links stay on their field when fields are added
  or moved (#41; save a graph once in this version first), the arrow keys go from the node search into its results (#40),
  and a graph with unsaved changes is marked in its tab (#44).
- The editor asks before unsaved changes are lost when you open or make another scene, or close it (#35).
- Play in a streamed scene no longer wakes scripts in cells that are out of reach (#32).
- Opening a project in another engine version always offers the upgrade, also while the old version is installed (#20).

### Roads

- **Road Network** (GameObject > Road Network): draw paths and they become a city's roads. Junctions, corners, crossings,
  bridges (with pillars) and tunnels are found from where the paths go, and again whenever one is moved.
- Each junction can have **traffic lights, stop signs, give way signs, a roundabout** or none: click it in the Scene view.
  Left on Automatic it depends on the roads that meet there. Lights change at the same time on every machine.
- Lanes, one-way and pavements for each road; street lamps and simple buildings for the whole network.
- **The ground follows the roads**: level beds, banks, cuttings and tunnels in the scene's Voxel Terrain. Your sculpting is
  never changed: move a road and the ground follows as you drag, delete it and the ground is as it was, plants included.
  In a running game the ground stays when a road is destroyed, and players can dig into roads.
- In C#: `AddRoad`, `SetJunction`, `GetSignal` (what a driver meets ahead), and `GetLots`, places for your own buildings.

### Curves

- **Curve Path** (GameObject > Curve Path): draw a line of points in the Scene view and it becomes a road, pipe or wall,
  with collision. With a Voxel Terrain, **Ground** levels a path under it, digs a tunnel along it, or both: a path in the
  open that turns into a tunnel where the ground is high. It follows the curve, and goes with it.
- `Curve` in C# works on its own, with or without a terrain or a scene: the place, direction and right-hand side at any
  distance, the nearest place, evenly spaced places, and road, pipe, wall or your own outline as a mesh.

### Voxel terrain

- **Changed: terrain is flat until your game shapes it.** The built-in noise is gone, with `seed`, `terrainScale` and
  `caveAmount`, so an Endless terrain without a generator is now flat. The open-world sample has a Hills script that shows
  how to make hills.
- `terrain.SetHeights` gives the ground its heights from a function or a table. `HeightAt` and `NormalAt` read them, also
  where nothing is loaded. `Flatten` levels a circle or a turned rectangle and returns its height, for a building.
  `PathAlong` and `TunnelAlong` follow a curve, and `Brush` has every brush. All are shared in multiplayer except
  `SetHeights`, which every machine calls itself.
- The edges between grass, dirt, rock, sand and snow are smooth lines instead of stairs.
- Fixed: thin cracks where loaded ground meets distant ground.
- New terrains have sand below -4 m instead of 0, so flat ground starts as grass.
- The ground is drawn with textures: grass, rock, sand, snow and dirt with bumps, laid on from three sides so cliffs do
  not stretch them, and blended along those bumps. The layer colours still set their colours. **Ground Textures** turns
  them off, and each layer takes a picture and normal map of your own. Flat-shaded and Blocky ground keeps plain colours.
- **Far Distance**: ground is drawn far beyond View Distance (2 km unless you change it), coarser the further off it is, in
  Endless mode and with Stream Tiles. Sculpting shows from afar too. Distant ground has no collision. Not for Blocky.
- Layers fade into each other instead of changing at a hard edge, and rock starts on gentler slopes. The default colours
  are more natural; a terrain that saved its own keeps them.
- Smoother slopes: samples are 256 times finer. Sculpted chunks still take less memory and smaller files than before, and
  ground that is all solid or all empty takes none.
- Lower levels of detail follow the real surface, and the thin cracks between them are gone.
- Sculpting saved by older versions is read. Older versions cannot read what this one saves.

### Exported games

- A game has its own icon on Windows, Linux and macOS too: in its window and, on Windows, on the program itself. It is
  `icon.png` in the project or its `src`, or the picture `icon` names in `project.tallow`; without one, Tallow's. Phones
  and the web now follow the same rule. Windows takes a picture of up to 256x256.
- Text boxes (`<input>`) in a game's interface use their own font, size, colours and background.
- A game's interface reaches the outermost pixels of the window.
- Fixed: a first-person game could start looking at the ground on Windows, where the mouse's position as the game opens
  counted as a movement.
- Fixed: a script method that takes nothing, a text or an interface element and returns a private type stopped the
  project from building.

### Blend shapes, bone maps and rigs

- The modeller duplicates a blend shape, and makes a mirrored copy of one for the other side of the model.
- A blend shape whose file does not say how it turns the surface (`.fbx` from Blender 5.0 and older) is lit properly:
  the turning is worked out from the model.
- Fixed: renaming or moving a model lost its bone map. It now goes along, also when the model is moved outside the
  editor, and is exported and imported with the model in packages.
- Fixed: renaming or moving a model that had been rigged, or its rigged copy, lost its rig, with the weights painted
  in it: the Rigging window started a new one. The rig now goes along with its model, and is found by the models named
  in it, so all three files can be called anything. A model that is not a `.glb` no longer loses its rig either once an
  object plays the rigged copy.
- Fixed: the Project window's Rename and Create boxes did not take the keyboard, so that what was typed worked the
  Scene view's shortcuts. A file renamed without an ending keeps the one it has.
- Mirrored names are found in more styles (`mixamorig:LeftArm`, `hand_l`, `eyeBlinkLeft`), for bones too.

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
- 2D over the network, with nothing but a Network Identity, as in 3D: bodies, players, sprites, 2D animation, lights and
  tiles are shared, for late joiners too, with prediction or in lockstep, on Rapier2D and Stampede2D.
- Fixed: in lockstep, a client could report a desync that was not one just after somebody joined.

### Added: blend shapes and animation files

- Blend shapes (morph targets, shape keys) from `.glb`, `.gltf` and `.fbx` models, on the CPU and with GPU skinning.
  Sliders on the Skinned Mesh Renderer, and from C# `SetBlendShapeWeight`, `GetBlendShapeWeight`, `BlendShapeCount`,
  `BlendShapeName` and `BlendShapeIndex`.
- The Animation window and `.tanim` clips key blend shapes by name. Animator Controllers fade, layer and blend them.
- The 3D modeller makes blend shapes: **Edit > Blend shapes** in the Model window. Every modelling tool keeps them
  fitting the model, and exporting, rigging and `.tmesh` files keep them.
- **Export Animations** saves animations without their model to a `.glb`. **Add Animations**, or dropping the file on a
  character in the Scene view, gives them to another one, retargeted between humanoids. Animation files from elsewhere
  work too, such as Mixamo's "without skin".

### Changed

- 3D contact callbacks of different body pairs in one tick now arrive in body order, not solver thread order.
- Builds without a 2D physics provider warn once per Play.
- **Make Editable Model** on a rigged character takes it in its rest pose and removes the Skinned Mesh Renderer. Before,
  it took the pose of the moment, and the character's own file went on being drawn.
- Rigging a character made from an editable model again takes the model as it is now, not the file written the first
  time.
- The first clip made for an object in the Animation window becomes its Animator's Default Clip.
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
- Exports stood still for ten minutes or longer, and could then fail, on networks whose IPv6 addresses lead nowhere.
- Web exports crashed when the engine's folder had a dot in its path, as the ones Tallow Manager makes do, and the Beef
  compiler was installed. A downloaded engine now always uses the web player it comes with.
- Android and iOS games could not be made with a downloaded engine: it came without Android's shaders, and releases came
  without the iOS player.
- C# `CharacterController.Teleport` did nothing before the character's first physics step.
- An `Animator` without a controller did not find the clips inside a rigged model: `Play` and `HasClip` now do, and
  `Speed`, `CurrentClip`, `IsFinished` and Default Clip work with them.
- What a script asked of an `Animator` in `Start` was lost, and `.tanim` clips did not move a model made while playing.
- An Animator Controller stayed in the pose of a `.tanim` state after moving on to one of the model's own clips.
- In a network session, a change of clip, state, material or sound on an object only one machine had could land on a
  different object on another machine.
- Players who joined late did not get an Animator Controller's state and parameters, and layer weights were not shared.
- `--game --project` ignored the project's `escapeQuits = 0`.
- `.fbx` models: a rig with no animations collapsed, and short bones of Blender's files were lost.
- A rigged model in the open scene went on showing its old file after the file was imported again.
- The whole editor window went blank when picking vertices of a dense model in the 3D modeller (from about 13,000).
- Colours painted in the 3D modeller came out too pale in exported `.glb` files.
- A rigged character made from an editable model stood still after its scene was loaded.
- **Record** in the Animation window could key bones that had not been touched, and copying one of the model's clips into
  the open one put its last key past the clip's end.
- An Animator asked for one of the model's clips after a `.tanim` clip could start in the middle of it.
- A Clip Library file that appeared after its character was loaded was not picked up.
- Possible crashes when tools and tests exit.
- Web builds: 32-bit compile errors and a stale C# binding manifest.

### Known limits

- Weights set with `SetBlendShapeWeight` are not shared in a network session; clips are. C# `EditMesh` cannot make blend
  shapes.
- Rapier2D is not available on the web, Android or iOS.
- The 2D physics is checked on Windows and macOS for every release. The 2D editors have not been tried there.
  See the [support matrix](docs/2d-suite/guide.md#support-matrix).

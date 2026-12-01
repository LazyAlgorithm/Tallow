# D12b: same-entity persistence and lifetime rows

Linux x64, Debug, 3D provider Jolt, planar provider Rapier2D, C# JIT, source
run: a headless player for the runtime rows and the editor (Vulkan window) for
the authoring and Play rows. No export. Base revision 9a5a7e25.

## Reproduce

```sh
./build.sh --config Debug
# The editor refuses to save a revision 2 scene while an older precompiled player exists.
BeefBuild -workspace=Player -config=Release -platform=Linux64
P="$PWD/tests/fixtures/2d-suite-mixed"
L=build/Debug_Linux64/TallowLauncher/TallowLauncher
dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$P" --engine-root "$PWD"
$L --game --project "$P" --scene Scenes/MixedLifetime.tscene --headless --frames 9000
# The editor check saves the scene and writes a prefab: run it on a copy.
cp -r "$P" /tmp/d12b-copy && sed -i '/^engine = /d' /tmp/d12b-copy/project.tallow
TALLOW_ROOT="$PWD" $L --editor --project /tmp/d12b-copy --scene Scenes/MixedLifetime.tscene --mixed-lifetime-check --frames 3000
```

The scene run adds an `engine =` line to `project.tallow`; do not commit it. The
editor adds the copy to its recent-projects list.

## Result

[Raw lines](lifetime-rows.txt). `D12b lifetime RESULT PASS checks=267 failed=0`
in two runs with identical `D12b` lines, and
`D12b editor RESULT PASS checks=58 failed=0`. The one expected
`Shared physics pose preparation failed (OwnerUnavailable)` line comes from
removing the 2D body under an explicit planar owner. `MixedRuntime` (170 and 168
checks), `MixedAuto3D`, `MixedPlanarOwner`, the D1 3D scene, the D5g playable and
`--tilemap-test` pass. `--physics2d-test` has no FAIL line before the known Debug
teardown fault (exit 133).

| Row | Evidence |
|---|---|
| undo | Editor: collider, 3D box and removed `Rigidbody2D` edits undo and redo, each object saving the same text |
| scene save/reopen | Editor: an edit and its reversal persist; ids, child reference, pose owner and settings kept |
| prefab | Editor: saved, two copies kept over save/reopen, removal undone. Player: distinct ids, own child references, destroy one, text round trip, instantiate again |
| play/stop twice | Editor: raw lines show one Awake, Start and Destroy per script per play; 2 3D and 3 2D bodies each time, none after Stop; no 2D world; earlier body references do not resolve; scene text restored |
| disable | Editor: components and object off remove one body per dimension and on restores one. Player: queries miss, actions refused, no second Awake/Start |
| remove body | Each dimension removed and added again; the other keeps working |
| scene reload, unload | Old handles invalid, runtime objects gone, Destroy matches Awake; additive load/unload twice |
| game save/load | In place twice and from another scene: position (±0.05 m), 2D velocity and spin, `[Saved]` field, removed and spawned objects once, `OnLoaded` once per load |
| destroy/disable/remove in contact callback | Six cases, one per action and dimension: one Destroy, no stale handle or query hit, no later stay; a disabled actor comes back with one body per dimension |

## Fixed here

- A save applied while its scene was starting dropped C# `[Saved]` values: the
  script had not woken. They are now held and applied as it wakes, then
  `OnLoaded` runs.
- The same load destroyed saved-as-removed objects late, so their scripts woke on
  dead objects (`ObjectDisposedException`). They are now removed before play.
- Game saves did not keep planar velocity. `SavedTransform` now writes
  `velocity2d` and `spin2d` for a dynamic `Rigidbody2D` that owns its motion;
  existing keys and 3D-only saves are unchanged.

## Limits

- A contact already captured in the same tick can still arrive after the actor is
  destroyed from a 3D callback (one further 3D enter) or after a body is removed
  (one further enter of that dimension). This is the existing dispatch.
- Removing a `Rigidbody` leaves no static 3D body until its collider is enabled
  again. Unchanged 3D behavior.
- The contact cases freeze 3D rotation: a 3D owner that tilts takes the planar
  body out (`UnsupportedFrame`, D12a).
- Undo keeps each object's saved text but makes a changed object again at the end
  of its siblings. Existing editor behavior.
- The editor check drives the editor's own undo, save, prefab and Play methods,
  not mouse input in the panels.
- Rendering, sample content, export, networking and other platforms remain
  (D12c-e, D13a).

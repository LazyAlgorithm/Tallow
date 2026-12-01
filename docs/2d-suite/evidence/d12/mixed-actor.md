# D12 part 1: same-entity mixed actor

Linux x64, Debug, 3D provider Jolt, planar provider Rapier2D, C# JIT, headless
source run (not the editor, not an export). Base revision 83fb3064.

## Reproduce

```sh
./build.sh --config Debug
P="$PWD/tests/fixtures/2d-suite-mixed"
dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$P" --engine-root "$PWD"
for s in MixedAuto3D MixedPlanarOwner; do
  build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$P" --scene Scenes/$s.tscene --headless --frames 9000
done
```

The run adds an `engine =` line to `project.tallow`; do not commit it.

## Result

Both scenes print `RESULT PASS checks=15 failed=[]`; lines are in
[mixed-actor.txt](mixed-actor.txt). Apart from the shutdown tick count, two runs
of each scene printed identical lines. The cloned baseline is unchanged: its
`D1 RESULT PASS` and `D5g playable RESULT PASS` still print, and
`--physics2d-test` ends at `D3a RESULT PASS` with no FAIL line before the known
Debug teardown trap (exit 133).

| Check | Covered by `MixedProbe` |
|---|---|
| composition | Both renderers, both bodies and colliders on one object; one script instance |
| owner, settled | Resolved owner; rest height on that world's floor (±0.05 m); X unchanged, Z=2 within 1e-5 |
| follow | Follower-world rays from side and below hit the actor within 1e-4 m |
| query2d, query3d | Each world's ray returns only its own floor over the same XY span |
| follower-refused, owner-accepts | Follower impulses/velocity refused (typed in 2D, `false` in 3D) |
| undeflected, peer-rests | Refused pushes move nothing; a follower-world peer comes to rest on the follower |
| typed-collisions, typed-triggers | One script receives both callback families, each naming only its typed peer |
| isolation | A body of each dimension falls through the other world's collider at equal XY |
| lifecycle | Awake and Start once; one Destroy line |
| actions | Planar velocity/impulse values, `Refused`, `UnknownBody`, pose policy write/read |

## Not covered yet

These D12 rows have no evidence from this part:

- an ECS query requiring all four components; a one-FixedUpdate-per-tick check;
- run-time owner switching, teleport, parent/unparent, moving/tilted/singular
  parents and the off-plane (tilt) variant;
- changing gravity or filters in one world without changing the other;
- rendering captures, camera masks/overlay, occlusion, sorting, shader
  diagnostics and the pixel/import checks (nothing here was rendered);
- undo, save/reopen, prefab, play/stop, reload, disable and destroy-in-callback;
- sample content: vector-authored UI art, normal-mapped sprite, tilemap, frame
  and skeletal animation on mixed objects, shared audio/UI/input;
- editor Play, packed and loose export comparison; explicit unsupported result
  for networked 2D bodies (the net layer has no `Rigidbody2D` support);
- other platforms (pending under D13a).

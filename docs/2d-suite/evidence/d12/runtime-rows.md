# D12a: same-entity runtime rows

Linux x64, Debug, 3D provider Jolt, planar provider Rapier2D, C# JIT, headless
source run (not the editor, not an export). Base revision b38ffef3.

## Reproduce

```sh
./build.sh --config Debug
P="$PWD/tests/fixtures/2d-suite-mixed"
dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$P" --engine-root "$PWD"
build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$P" --scene Scenes/MixedRuntime.tscene --headless --frames 9000
build/Debug_Linux64/TallowLauncher/TallowLauncher --physics2d-test
```

The scene run adds an `engine =` line to `project.tallow`; do not commit it.

## Result

[Raw lines](runtime-rows.txt). The actor probe passes 170 checks and the
isolation probe 168; two runs printed identical result lines. The one expected
`Shared physics pose preparation failed (OwnerUnavailable)` line comes from the
off-plane tilt case under an explicit planar owner. `MixedAuto3D`,
`MixedPlanarOwner`, the D1 3D scene and the D5g playable still pass.
`--physics2d-test` has no FAIL line before the known Debug teardown fault (exit
133, once 139 in this session), and `--tilemap-test` passes.

| Row | Evidence |
|---|---|
| four-component query | Native: one entity matches sprite + mesh + both bodies; partial objects do not |
| one step per tick | Every observed `FixedUpdate` delta of a commanded motion equals velocity / 60 (1e-4) |
| owner switch | Auto/3D → 2D → 3D → Transform → 2D: pose held, follower velocity zero, only the owner accepts pushes |
| teleport | Both owners: pose written once, Z carried, owner velocity retained, both worlds' colliders follow |
| parent | Parent/unparent keeps the world pose; a moved parent applies once; an in-plane turned parent stays valid |
| invalid frames | Tilted and sheared report `UnsupportedFrame`, singular reports `InvalidParent`; pose untouched, no planar collider, recovery when valid |
| off-plane actor | Refused under the explicit 2D owner; Auto drives it in 3D with the tilt kept |
| gravity | Each world's per-tick velocity gain matches its own gravity while either one changes |
| filters | A 2D mask change and a 3D layer change each drop only their own world's resting body |

## Fixed here

- A 3D pose follower moved by a Transform edit kept the velocity of
  `MoveKinematic` and drifted away without limit. Followers are now placed with
  no velocity, and velocity is cleared when a body enters the role.
- An unowned planar body with a tilted, sheared or singular frame reported
  `SynchronizationPending`; its handles now report the frame error.
- C# read the default all-bits `Collider2D.Mask` as 0 and writing `-1` was
  ignored. Both now round-trip.

## Limits

- The D2 table asks for residual tilt preserved under an explicit 2D owner. The
  D2 validity rule disables a tilted planar collider, and the implementation
  follows that rule: the 2D owner is unavailable, the pose is frozen and the
  tilt is never flattened. Tilt carried under a live 2D owner is not shown.
- Changing a 3D body's layer does not wake it if it is asleep; the probe sets a
  small velocity. This is unchanged 3D behavior.
- Interpolation reset on teleport was not checked.
- Persistence and lifetime, rendering, sample content, editor Play and export,
  networking and other platforms remain (D12b-e, D13a).

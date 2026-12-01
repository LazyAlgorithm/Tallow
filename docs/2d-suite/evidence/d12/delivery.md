# D12e: delivery and networked 2D bodies

Linux x64, Debug, Vulkan on an NVIDIA GeForce RTX 3070 (driver 620.70.06), C#
JIT. Source run, editor Play, packed export and loose export. Engine revision
09aebcd5; only the check script and this evidence changed afterwards.

## Reproduce

```sh
export PATH="$HOME/.dotnet:$PATH" DOTNET_ROOT="$HOME/.dotnet"
./build.sh --config Debug
# The exporter reuses an existing player even when it is older than the engine.
BeefBuild -workspace=Player -config=Debug -platform=Linux64
python3 docs/2d-suite/evidence/d12/delivery-check.py "$PWD" /tmp/d12e-delivery  # a new directory; needs a display
python3 docs/2d-suite/evidence/d12/network-check.py "$PWD" /tmp/d12e-network    # a new directory; headless
```

[Raw lines](delivery-results.txt): delivery 105 checks PASS, network 13 PASS.

## Editor Play and exports

| Scene | Source, editor Play, packed, loose |
|---|---|
| `MixedAuto3D`, `MixedPlanarOwner` | PASS 15; same lines and pose hashes (editor tick total differs: it runs more frames) |
| `MixedRuntime` | PASS 170 and 168; same lines |
| `MixedLifetime` | PASS 267; 78 identical lines |
| `MixedRender` | probe PASS, same line; the expected sprite shader warning in all four |
| `MixedContent` | puppet, world 13 and UI 5 PASS with the scripted input; same lines |
| `MixedNetwork` | PASS, `support=Unsupported`, one warning |
| D1 `Baseline3D` | PASS; same lines |

Every run exits 0 with no other warning or error line. `MixedRuntime` and
`MixedLifetime` print the expected `OwnerUnavailable` line once.

### Captures

At 640x360, for `MixedRender` and `MixedContent`:

| Compared with the source run | Pixels differing by more than 2 |
|---|---|
| packed and loose, default import settings | 427 and 20877; packed and loose are identical |
| packed, `compression = 0` on every picture | 0 and 0 |

The difference is the export's block compression of pictures, which existing
`.import` defaults keep for 2D and 3D alike. Pixel art that must match exactly
needs `compression = 0` in its `.import` (**Use a compressed copy in builds**
off in the texture import Inspector).

The editor captures hold the whole editor window, so they were looked at, not
pixel compared: both Game views show the same content as the source run.

## Networked 2D bodies: unsupported

`Engine/src/Physics/PhysicsNetwork2D.bf`. In a session, over a dedicated server
and one client on loopback:

- C# `Rigidbody2D.NetworkSupport` reports `Unsupported` (`NoSession` offline).
- The session warns once: 2D body state is not replicated, predicted or run in
  lockstep, so each machine simulates its 2D bodies on its own.
- Lockstep is refused with a reason.
- The client predicts the 3D-only peer and not the object that also has a
  `Rigidbody2D`.

## Regression run

On 09aebcd5, after the builds above:

| Run | Result |
|---|---|
| `content-check.py`, `render-check.py` | PASS 42, PASS 191 |
| editor `--mixed-lifetime-check` on a fixture copy | PASS 58 |
| D3c, D5g, D10 and D11a baseline scenes | PASS |
| `test_physics2d_surface.py --sanitize` | exit 0 |
| `--render2d-test`, `--image2d-test`, `--tilemap-test`, `--tileset-test`, `--tilemap-editor-test` | PASS |
| `--sprite-asset-test`, `--sprite-atlas-test`, `--sprite-reference-test`, `--sprite-editor-test` | PASS |
| `--animator2d-test`, `--motion2d-test`, `--skeleton2d-test`, `--skin2d-test` | PASS |
| `--animation2d-editor-test`, `--motion2d-editor-test`, `--rig2d-editor-test` | PASS |
| `--daynight-net-test` (3D network session) | PASS |
| `--physics2d-test` | 102 PASS lines, no FAIL, then the known Debug teardown trap (exit 133) |

## D12 against its evidence

| D12 requirement | Evidence |
|---|---|
| sample GameObjects mixing sprites, meshes, vector UI art, normal maps, tilemap, frame and skeletal animation, both bodies, audio, UI, input | [content](content.md) |
| D2 same-entity fixture; each world sees only its own contacts | [part 1](mixed-actor.md), [runtime rows](runtime-rows.md) |
| ECS components and C# scripts on one object, one script with both collision callbacks | [part 1](mixed-actor.md), [lifetime rows](lifetime-rows.md) |
| separate and composited cameras, occlusion, sorting | [rendering](rendering.md) |
| play mode, prefab, scene reload, save/load | [lifetime rows](lifetime-rows.md), editor Play above |
| networked 2D bodies | unsupported, above |
| composition without conversion | [content](content.md) |
| editor and standalone delivery | above |

## Limits

- Linux x64 Debug with C# JIT only. Release exports, NativeAOT, other platforms,
  GPUs and graphics backends are D13a.
- Networking was checked on loopback with one client. A 3D body on an object
  that also has a `Rigidbody2D` is not predicted either.
- The sample tile sheet has touching regions and no atlas, so at fractional
  camera scales (the editor Game view here) thin seams show between tiles. This
  is the [D9 seam limit](../d9/tilemap-runtime.md#seams); an extruded atlas
  removes it.
- The limits in [content](content.md) (simulated input, sound not heard) and
  [rendering](rendering.md) (no camera object-layer culling mask; no sprite
  custom shader, overlay material or tint) remain.

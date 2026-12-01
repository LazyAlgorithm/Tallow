# D12d: sample content on mixed GameObjects

Linux x64, Debug, Vulkan on an NVIDIA GeForce RTX 3070 (driver 620.70.06), C#
JIT, source runs (not the editor, not an export). Base revision 9e4e3446.

## Reproduce

```sh
export PATH="$HOME/.dotnet:$PATH" DOTNET_ROOT="$HOME/.dotnet"
python3 tools/build_rapier2d.py            # picks up provider change 0003
./build.sh --config Debug
python3 tools/test_physics2d_surface.py --sanitize
python3 docs/2d-suite/evidence/d12/content-check.py "$PWD" /tmp/d12d-captures   # a new directory; needs a display
```

One run by hand (writes the `engine =` line of the fixture's `project.tallow`):

```sh
P="$PWD/tests/fixtures/2d-suite-mixed"
dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$P" --engine-root "$PWD"
build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$P" --scene Scenes/MixedContent.tscene \
    --fixed-step --frames 450 --input-script "$P/src/mixed-content.input"
```

## Result

[42 checks pass](content-results.txt). Captures, left to right and top to
bottom: start, end of the scripted run, lamp moved left, normal map removed.

![D12d captures](content-captures.png)

`Scenes/MixedContent.tscene` uses ordinary GameObjects holding shared, 2D and
3D components side by side. Nothing is converted between the two sets.

| Content | Objects | Evidence |
|---|---|---|
| vector-authored UI art | HUD `UIDocument`, Badge sprite | `Art/badge.timage` re-exports `Art/badge.png` byte for byte; UI pixels equal the export's texels; the world sprite and UI image are independent |
| normal-mapped sprite | Hero, Lamp (`Light2D` plus unlit cube) | removing the map or moving the lamp changes the shading; the lamp brightens it |
| tilemap | Ground (`Tilemap` plus 3D `BoxCollider`) | both rows draw and vanish with the component; 2D and 3D rays hit it; the hero stands on it |
| frame animation | Blinker (sprite, `Animator2D`, cube) | both frames in script state and on screen |
| skeletal animation | Puppet (`Skeleton2D`, `Animator2D`, 3D body) | bone positions and drawn hand move; its 3D body hops |
| mixed physics | Hero (both bodies, Physics2D owns the pose), Crate | 2D reports Ground, 3D reports the Crate, neither sees the other's contact |
| shared audio, UI, input | Hero and HUD `AudioSource`, one input script | D walks the hero; Space hops the hero and the 3D puppet and plays a sound; controller presses click the HUD button, which plays a sound and updates its text |

## Regression run

Rerun on a6fe1ff1, Linux x64 Debug, after `build_rapier2d.py`, `build.sh` and a
Release player build:

| Run | Result |
|---|---|
| `content-check.py` | PASS 42; lines identical to `content-results.txt` |
| `render-check.py` (D12c) | PASS 191 |
| `MixedAuto3D`, `MixedPlanarOwner` | PASS 15 each; pose hashes equal [part 1](mixed-actor.txt) |
| `MixedRuntime`, `MixedLifetime` | PASS 170 and 168; PASS 267 |
| editor `--mixed-lifetime-check` on a fixture copy | PASS 58 |
| D1 3D, D3c, D5g, D10 and D11a baseline scenes | PASS |
| `test_physics2d_surface.py --sanitize` (includes follower contacts) | exit 0 |
| `--render2d-test`, `--tilemap-test`, `--skeleton2d-test`, `--motion2d-test`, `--animator2d-test`, `--skin2d-test`, `--image2d-test` | PASS |
| `--motion2d-editor-test`, `--animation2d-editor-test`, `--rig2d-editor-test` | PASS |
| `--physics2d-test` | no FAIL line, last result `D3a RESULT PASS`, then the known Debug teardown trap (exit 133) |

`MixedRuntime` and `MixedLifetime` print `Shared physics pose preparation failed
(OwnerUnavailable)` once, as in their recorded D12a and D12b lines.

## Engine changes

- **2D jump panic (fixed).** A dynamic 2D body jumping off its support stopped
  the 2D world for good: `2D physics fixed step failed`, from a Rapier2D solver
  panic. The engine's contact refresh after each step caused it. See
  `third_party/rapier2d/README.md`, provider change 0003. The added case in
  `tests/physics2d/follower-contacts.cpp` fails with the old archive and passes
  with the new one. An existing prebuilt 2D archive must be rebuilt.
- `--input-script <file>` replays keys and controller buttons at given frames
  (`Engine/src/Core/InputScript.bf`).
- `--image2d-export <document.timage>` exports a vector or raster document
  without the editor.

## Limits

- UI is drawn and clicked only in windowed runs; headless reports it NOT-RUN.
- Input is simulated. No physical keyboard, mouse or controller was used.
- Sounds were checked through `AudioSource.IsPlaying` and clip length, not by
  listening. Capture runs set volume 0.
- The refresh fix rebuilds the 2D solver's contact graph on every refreshed
  step. Its cost in large scenes was not measured.
- A `SpriteRenderer` with a plain texture draws nothing until Source Size,
  Region or Size is set. An image-frame clip clears Source Size and Region
  while it plays, so that renderer needs an explicit Size (Blinker). Existing
  behaviour, not changed here.
- Editor Play, packed and loose export and networked 2D bodies are D12e.

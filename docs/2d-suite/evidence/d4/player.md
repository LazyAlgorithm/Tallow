# D4c4: exported-player verification with a plain texture

Scope: the last part of D4c. A committed 2D fixture (plain 8x8 PNG) is exported for Linux and run in the exported
player: pixel alignment, overlapping layer/order/ID order and frustum culling.

## Fixture

`tests/fixtures/2d-suite-sprite-player` (960x540 window, a 320x180 reference at 3x, so a 60x30 texel sprite is
exactly 180x90 screen pixels):

- `src/Textures/plain.png`: one 8x8 picture, white except a black bottom-right quarter. The quarter proves the
  exported texture is sampled rather than the white fallback.
- `src/Scenes/SpritePlayer.tscene`: a pixel-perfect orthographic camera and
  - `Alignment` (green, layer 0) at x -0.8, alone, to measure the quad's edges;
  - `OverlapBlueTop` (blue, layer 2), `OverlapGreen` (layer 0, order 1), `OverlapRed` (layer 0, order 0) at x 0.
    Blue has the lowest object ID, so blue on top proves layer/order outranks the ID tie-break;
  - `IdTieRed` (ID 6) and `IdTieBlue` (ID 7), same layer/order/depth at x 0.8: the higher ID draws last, on top;
  - `Culled` (magenta) at x 100, far outside the camera's -1.6..1.6 frustum;
  - `TextureProof` (white) at x -0.8, y -0.6, showing the picture's four quarters.

## Verification

```
BEEFBUILD  Player workspace, Debug Linux64          # PASS (warnings only)
Tallow.Build export tests/fixtures/2d-suite-sprite-player \
    --output /tmp/d4c4-export-linux3 --platform linux --config Debug \
    --csharp-runtime jit --engine-root <worktree>   # packaged, Textures: 1 compressed
/tmp/d4c4-export-linux3/SpritePlayer2D --game /tmp/d4c4-export-linux3 --headless --frames 120   # exit 0
/tmp/d4c4-export-linux3/SpritePlayer2D --game /tmp/d4c4-export-linux3 --render2d-test
    # D4 sprite-authoring PASS, D4b sprite-pass PASS, D4c camera-render PASS, D4c3 camera-composition PASS
/tmp/d4c4-export-linux3/SpritePlayer2D --game /tmp/d4c4-export-linux3 --frames 60 --screenshot run1.png
    # run again to run2.png: exit 0 both, identical PNGs (sha256 e9267da0...), 960x540 Vulkan
python3 docs/2d-suite/evidence/d4/player-check.py run1.png run2.png    # RESULT PASS
```

The exported player's own `--render2d-test` (the binary the export ships) includes the D4b check "the sprite outside
the frustum is culled"; culling is CPU-side, so it cannot be distinguished in a picture (the GPU clips a stray
quad too), and this is where the exported player proves it. The screenshot then confirms the gathered sprites only.

`player-check.py` reads the two PNGs and checked (all PASS):

- The two runs are pixel-identical; size 960x540.
- Alignment: green at its centre; green at x 150/329, y 225/314 (the inside of each edge); black at x 149/330 and y
  224/315. The 180x90 extent is exactly the 60x30 texels at 3x, on whole screen pixels.
- Layer/order: the blue quad (lowest ID) covers the green and red at x 435.
- ID tie: the blue quad (higher ID) covers red at x 675.
- Texture: white at the picture's top-left, top-right and bottom-left quarters, black at its bottom-right quarter.
- No magenta pixel anywhere: the off-frustum sprite contributes nothing.

The launcher's `--render2d-test` still passes all four blocks, the component catalog matches, and the baseline
`--headless --frames 9000` still reports `D1 RESULT PASS y=0.4800` and `D3b5 managed-authoring RESULT PASS`, exit 0.

## Notes

- The checkout's precompiled `Player/build/Debug_Linux64/TallowPlayer` predated the sprite component: an export from
  it warned "component Tallow.SpriteRenderer ... this build does not have". Rebuilding the Player workspace from the
  current engine made the exported player draw the fixture. Build products are ignored.
- The fixture is plain PNG + text scene only; no C# scripts, so no probe was needed for the visual checks.

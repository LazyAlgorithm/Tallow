# D11a (part 5): skinning cost, deformation and deterministic playback

Measurements and checks on the [D11 rigs](../d11/runtime.md) and [skeletal playback](animation.md).

**Decision: skinning stays on the CPU.** No GPU skinning path was added to the engine. The numbers below say when
that stops being enough.

## Cost

Linux x64 Release, Ryzen 9 7900X, GeForce RTX 3070 (driver 620.70.06), Vulkan. Generated rigs, every one animating,
all in every camera's view (medians; full tables: [CPU stages](skinning-cpu.txt), [CPU against GPU](skinning-gpu.txt)).

| rig | bones / slots / vertices per attachment / influences |
|---|---|
| small | 5 / 4 / 8 / 2 |
| character | 24 / 16 / 24 / 2 |
| detailed | 64 / 24 / 80 / 4 |

CPU path, one camera, by stage (`--skin2d-bench`, no window; ms per frame):

| rig x skeletons | drawn vertices | pose evaluate | skin | vertex expansion, sort, batch | 1 camera | 4 cameras |
|---|---|---|---|---|---|---|
| character x 20 | 21,120 | 0.049 | 0.035 | 0.220 | 0.303 | 1.210 |
| character x 100 | 105,600 | 0.092 | 0.175 | 1.105 | 1.372 | 5.475 |
| detailed x 20 | 112,320 | 0.075 | 0.197 | 1.136 | 1.407 | 5.604 |
| detailed x 100 | 561,600 | 1.174 | 0.982 | 5.652 | 7.807 | 31.041 |

Against the vertex shader prototype (`tools/skin2d_bench.py`; offscreen 1920x1080; app CPU is the time to gather or
solve and submit):

| rig x skeletons, cameras | app CPU ms: CPU / GPU | whole frame ms: CPU / GPU | GPU ms: CPU / GPU | upload KiB: CPU / GPU | draws: CPU / GPU |
|---|---|---|---|---|---|
| character x 20, 1 | 0.282 / 0.022 | 0.346 / 0.061 | 0.013 / 0.012 | 495 / 15 | 1 / 20 |
| character x 100, 1 | 1.412 / 0.112 | 1.579 / 0.184 | 0.030 / 0.018 | 2475 / 75 | 1 / 100 |
| character x 100, 4 | 7.350 / 0.135 | 9.199 / 0.352 | 0.107 / 0.188 | 9900 / 300 | 4 / 400 |
| detailed x 100, 1 | 7.778 / 0.391 | 10.323 / 0.524 | 0.449 / 0.345 | 13163 / 200 | 1 / 100 |
| detailed x 100, 4 | 33.948 / 0.420 | 44.967 / 0.882 | 3.409 / 0.713 | 52650 / 800 | 4 / 400 |

Both paths drew the same picture in all 27 cases: no pixel differed by more than 8/255 in any channel.

What this shows:

- Poses are sampled, solved and skinned again for every camera that gathers a skeleton, so cost rises in proportion
  to cameras. A skeleton out of view is posed and skinned too, because its bounds come from the posed vertices.
- Up to about 20 character-sized skeletons the CPU path costs about 0.3 ms a camera. 100 detailed skeletons take half
  of a 60 Hz frame with one camera and miss it with four.
- Skinning itself is a small share (13% for 100 characters or detailed rigs). Expanding to triangle vertices, sorting
  and batching is 72-81%, then uploaded again for each camera.
- The prototype is the GPU path's best case: one static indexed mesh and draw per skeleton in setup draw order, no
  attachment or draw order changes, culling bounds, sorting against other sprites, lighting, or more than 64 bones.
  An engine path would give back part of the gap, and one draw per skeleton breaks the sprite pass's batching.
- If large crowds become a goal, estimated from the stages (not measured): keeping a frame's poses and skinned
  vertices for later cameras could save at most about 19% (100 characters) or 28% (100 detailed) of each further
  camera's gather. Indexed drawing or a GPU path addresses the larger share.

## Deformation quality

`--skin2d-test` bends a 200 x 40 strip (a vertex pair every 10) at its middle, with four weightings. Joint width and
narrowest pair are shares of the setup width; inverted counts triangles turned over, of 40.

| weights | bend 90: joint / narrowest / area / inverted | bend 150: joint / narrowest / area / inverted |
|---|---|---|
| hard: each pair on one bone | 1.000 / 1.000 / 0.975 / 1 | 1.000 / 1.000 / 0.953 / 1 |
| ring: joint pair half and half | 0.707 / 0.707 / 0.975 / 1 | 0.259 / 0.259 / 0.953 / 1 |
| smooth: smoothstep over 80 units | 0.707 / 0.707 / 0.945 / 0 | 0.259 / 0.259 / 0.897 / 1 |
| helper: half-angle bone at the joint | 1.000 / 0.924 / 0.978 / 0 | 1.000 / 0.793 / 0.944 / 0 |

- Blending two bones narrows the joint to cos(bend / 2): 0.866 at 60 degrees, 0.5 at 120.
- Rigid weights keep their width but fold over on the inside of the bend.
- Smooth weights have no inverted triangle up to 90 degrees and one at 120.
- A helper bone turning half as far (a `transform` constraint with mix 0.5), blended towards from both sides, keeps
  the joint's width, narrows no further than cos(bend / 4) and inverted nothing up to 150 degrees. Use it for joints
  that bend past about 90 degrees. Its inner edge still shows a notch (capture below).

These figures hold for this geometry; weight spread and vertex spacing change them. Dual quaternion style or other
non-linear skinning is not offered.

![The four weightings bent 110 degrees: hard, ring (top), smooth, helper (bottom)](skinning-bend.png)

## Animation events and deterministic playback

The same gate plays three character skeletons for 3.125 s and compares every gathered vertex at eight times, and every
event.

- Bit-identical vertices and the same events: the same steps again; 0, 1 or 4 extra camera gathers after each update
  (including a camera seeing only part of the scene); steps of 1/8, 1/64, 1/256 s and a mixed binary sequence; cooked
  rig and motion files without their sources.
- Steps of 1/30, 1/60, 1/144 s and an uneven sequence: no vertex difference at the printed 8 decimals (the gate allows
  0.1 mm), same events.
- Each skeleton raised exactly ten events (start, quarter and half in three passes, then the fourth start).
- The Debug and Release builds gave the same output, including vertex hash `FDA1673E97CFC018`.

This is one machine and instruction set; equality across platforms or compilers is not claimed.

## Fix found by the measurement

The sprite pass shared one dynamic vertex buffer between views. bgfx applies a frame's buffer updates before its
draws, so every view drew the last view's vertices. It now keeps one buffer per view id
(`Engine/src/Render/SpriteRenderPass.bf`); the multi-camera comparisons above, whose cameras look from different
places, match with it.

## Rendered capture

Exported Linux player, loading from the pack: `Scenes/Animated.tscene` of `tests/fixtures/2d-skeleton`, one rig and
motion at animator speeds 0, 0.25, 0.5 and 0.75, so the one frame holds four phases.

![Four copies of the animated skeleton at different phases](skinning-animated.png)

## Reproduce

```sh
./build.sh --config Debug && ./build.sh --config Release
export TALLOW_ROOT="$PWD"
L=build/Release_Linux64/TallowLauncher/TallowLauncher
$L --headless --skin2d-test
$L --skin2d-bench
python3 tools/skin2d_bench.py        # needs a display
# Capture: export tests/fixtures/2d-skeleton (a scratch copy), then
<export>/Skeleton2D --game <export> --scene Scenes/Animated.tscene --frames 400 --screenshot out.png
```

## Verification (2026-11-30, Linux x64)

- `./build.sh` Debug and Release passed; `Tallow.Build` and `Tallow.ManagedRuntime` built with no warnings.
- `--skin2d-test` 45 checks PASS (Debug and Release); `--skin2d-bench` and the GPU comparison PASS (Release).
- Debug gates PASS: skeleton2d 210, motion2d 103, motion2d editor 269, rig2d editor 371, animator2d 83,
  animation2d editor 132, render2d, sprite asset 95, atlas 121, reference 113, editor 110, tilemap 75, tileset 133,
  tilemap editor 143, image2d. `--physics2d-test` printed 101 `RESULT PASS` and no failure, then the previously
  recorded Debug teardown exit 133.
- Baseline fixture: `Skeleton2DPosing`, `Animator2DEvents`, `Callbacks2D` and the D1 `Baseline3D` managed results PASS.
- `gen_csharp_components.py --check` matches a freshly written component catalog.

Not covered: Windows, macOS, mobile and web, AOT, OpenGL, integrated or low-end GPUs, lit skinned sprites in the
benchmark, and pointer-driven editor interaction.

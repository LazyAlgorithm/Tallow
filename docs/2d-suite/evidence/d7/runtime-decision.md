# D7d: runtime vector rendering decision

## Decision

**A runtime vector renderer is out of scope for the 2D suite.** The player draws exported raster textures through
the existing sprite pass. Vector source (`tvec` in `.timage`) stays editable authoring data: edit it in the image
editor, set the export scale, export, and reference the exported picture from a `SpriteRenderer`. No runtime
component, shader or `tvec` loader is added.

Reasons, from the measurements and code facts below:

1. The existing CPU rasterizer (single threaded) is too slow to redraw layers every frame: at 1× the icon takes
   0.4 ms of a 16.7 ms frame, the UI panel 5.5 ms, the 256×256 character 15.9 ms, the 1920×1080 backdrop 69 ms and
   the 2000-star layer 282 ms.
2. The exported texture is cheap to draw and its cost does not depend on drawing complexity beyond the texture's
   size: a full-screen 1920×1080 layer costs 0.13 ms in the sprite pass, 100 overlapping copies (207 M pixels)
   2.5 ms, on the test card.
3. A GPU vector renderer would replace 2 triangles per layer with the layer's flattened geometry (about 1,000 to
   31,000 triangles for the icon, panel and character at 1×, 85,000 for the backdrop, 766,000 for the stars) and would
   need new geometry whenever the scale changes: flattening and stroking alone take 0.05 / 0.57 / 2.6 / 4.8 / 53 ms
   at 1× for those five.
4. It would need new work on every shader backend and in the render targets (next sections).

The price of the decision is resolution and memory: a raster export is sharp only up to its export scale, and the
backdrop at 4× is 127 MiB of RGBA8 (169 MiB with mips) against 180 KiB of source.

## Method

- `Engine/src/Image2D/VectorBench.bf`; five generated drawings, identical on every run:

  | case | canvas | content |
  |---|---|---|
  | icon | 64×64 | rounded rect, circle, star, three lines |
  | ui-panel | 512×256 | panel with 24 buttons, badges and bars |
  | character | 256×256 | 120 smooth closed curves, filled and stroked, a third translucent |
  | background | 1920×1080 | sky, 12 hills, 300 trees |
  | dense | 1024×1024 | 2000 small outlined translucent stars (a deliberately heavy layer) |

- CPU (`--image2d-vector-bench`, no window): median of 5 to 50 samples (export: 3). "parse" reads the `tvec` text,
  "geometry" flattens and strokes it, "coverage" rasterizes every row, "composite" is `ImageDocument.CompositeScaled`
  (all three plus blending and resolving), "PNG export" is composite, encode and atomic write. Single threaded.
- Draw (`--image2d-vector-bench gpu`, window): each drawing exported to PNG at 1× and 2× without an `.import` file,
  so with the engine's default texture options (mipmapped; compression applies only in builds, so none here) and
  drawn by `SpriteRenderer` texel for pixel into a 1920×1080 view (clipped when larger), as one sprite or as 100
  overlapping sprites. Vsync off, 30 warm-up and 180 measured frames; each GPU and CPU cell is the median of three
  runs.
- Release build, Linux x86_64, AMD Ryzen 9 7900X, NVIDIA RTX 3070 (driver 620.70.06), Vulkan.

```
BeefBuild -workspace=... -config=Release -platform=Linux64 -verbosity=minimal   # PASS
TALLOW_ROOT=<worktree> build/Release_Linux64/TallowLauncher/TallowLauncher --image2d-vector-bench       # D7d vector-bench RESULT PASS, twice
TALLOW_ROOT=<worktree> build/Release_Linux64/TallowLauncher/TallowLauncher --image2d-vector-bench gpu   # D7d vector-draw-bench RESULT PASS, three times
```

The two CPU runs differed by at most 7% in any timing; sizes and geometry counts were identical. The three draw
runs differed by less than 0.015 ms in the GPU column; a fourth, on the final binary, was within 0.03 ms of the
table.

Other checks after the change (Debug Linux64 and Release builds clean): `--image2d-test` all D6 and D7 gates PASS;
`--game --project tests/fixtures/2d-suite-baseline --headless --frames 9000` D1 RESULT PASS y=0.4800, unchanged. The
raster change only adds counters.

## CPU rasterization at export scales (ms)

| case | scale | output px | parse | geometry | coverage | composite | PNG export |
|---|---|---|---|---|---|---|---|
| icon | 0.5× | 32x32 | 0.006 | 0.035 | 0.112 | 0.162 | 0.279 |
| icon | 1× | 64x64 | 0.006 | 0.053 | 0.294 | 0.399 | 0.650 |
| icon | 2× | 128x128 | 0.007 | 0.085 | 0.834 | 1.054 | 1.717 |
| icon | 4× | 256x256 | 0.008 | 0.131 | 2.270 | 2.922 | 5.143 |
| ui-panel | 0.5× | 256x128 | 0.094 | 0.408 | 1.468 | 2.248 | 2.861 |
| ui-panel | 1× | 512x256 | 0.094 | 0.570 | 3.669 | 5.537 | 9.187 |
| ui-panel | 2× | 1024x512 | 0.093 | 0.797 | 10.778 | 16.160 | 33.303 |
| ui-panel | 4× | 2048x1024 | 0.098 | 1.138 | 32.887 | 52.420 | 124.499 |
| character | 0.5× | 128x128 | 0.235 | 1.802 | 5.946 | 8.114 | 9.401 |
| character | 1× | 256x256 | 0.232 | 2.556 | 12.888 | 15.946 | 19.689 |
| character | 2× | 512x512 | 0.233 | 3.633 | 28.757 | 34.266 | 45.362 |
| character | 4× | 1024x1024 | 0.239 | 5.221 | 70.060 | 81.895 | 118.343 |
| background | 0.5× | 960x540 | 0.669 | 3.334 | 18.711 | 27.275 | 50.704 |
| background | 1× | 1920x1080 | 0.672 | 4.766 | 45.597 | 69.185 | 152.202 |
| background | 2× | 3840x2160 | 0.662 | 7.230 | 122.147 | 202.405 | 516.152 |
| background | 4× | 7680x4320 | 0.657 | 11.038 | 365.900 | 665.074 | 1925.630 |
| dense | 0.5× | 512x512 | 3.640 | 32.633 | 93.284 | 151.686 | 156.725 |
| dense | 1× | 1024x1024 | 3.632 | 52.804 | 195.698 | 282.305 | 337.321 |
| dense | 2× | 2048x2048 | 3.628 | 76.966 | 434.525 | 559.412 | 773.880 |
| dense | 4× | 4096x4096 | 3.650 | 113.694 | 1041.027 | 1273.765 | 1955.963 |

## Size and geometry at export scales

`triangles` is what fanning every flattened contour would give. Strokes are built as a union of overlapping pieces
(segment quads, joins, caps), so a dedicated stroke tessellator would emit fewer; read it as the order of magnitude.
`writes/pixel` is shape-over-pixel writes per output pixel, the blending a painter's-order vector draw repeats.

| case | scale | paths | source bytes | PNG bytes | RGBA8 KiB | with mips KiB | shapes | triangles | writes/pixel |
|---|---|---|---|---|---|---|---|---|---|
| icon | 0.5× | 6 | 1580 | 1366 | 4 | 5 | 8 | 750 | 1.60 |
| icon | 1× | 6 | 1580 | 2833 | 16 | 21 | 8 | 1049 | 1.38 |
| icon | 2× | 6 | 1580 | 6371 | 64 | 85 | 8 | 1457 | 1.34 |
| icon | 4× | 6 | 1580 | 13863 | 256 | 341 | 8 | 2082 | 1.32 |
| ui-panel | 0.5× | 73 | 25019 | 3362 | 128 | 170 | 98 | 10697 | 2.06 |
| ui-panel | 1× | 73 | 25019 | 14019 | 512 | 682 | 98 | 14885 | 1.94 |
| ui-panel | 2× | 73 | 25019 | 40568 | 2048 | 2730 | 98 | 20787 | 1.93 |
| ui-panel | 4× | 73 | 25019 | 125031 | 8192 | 10922 | 98 | 29046 | 1.90 |
| character | 0.5× | 120 | 65020 | 23626 | 64 | 85 | 240 | 21932 | 3.26 |
| character | 1× | 120 | 65020 | 63586 | 256 | 341 | 240 | 30592 | 2.88 |
| character | 2× | 120 | 65020 | 149376 | 1024 | 1365 | 240 | 42728 | 2.69 |
| character | 4× | 120 | 65020 | 326282 | 4096 | 5461 | 240 | 59864 | 2.59 |
| background | 0.5× | 613 | 184661 | 191435 | 2025 | 2699 | 913 | 60725 | 2.31 |
| background | 1× | 613 | 184661 | 488953 | 8100 | 10799 | 913 | 85279 | 2.26 |
| background | 2× | 613 | 184661 | 1199684 | 32400 | 43199 | 913 | 119543 | 2.24 |
| background | 4× | 613 | 184661 | 3077576 | 129600 | 172799 | 913 | 167865 | 2.23 |
| dense | 0.5× | 2000 | 974012 | 592052 | 1024 | 1365 | 4000 | 540956 | 1.20 |
| dense | 1× | 2000 | 974012 | 1606666 | 4096 | 5461 | 4000 | 766085 | 0.92 |
| dense | 2× | 2000 | 974012 | 3984066 | 16384 | 21845 | 4000 | 1067857 | 0.77 |
| dense | 4× | 2000 | 974012 | 9049174 | 65536 | 87381 | 4000 | 1531760 | 0.70 |

## Drawing the exported textures

| case | export scale | texture px | sprites | M pixels drawn | sprite pass GPU ms | view render CPU ms |
|---|---|---|---|---|---|---|
| (empty view) | - | - | 0 | 0.00 | - | 0.013 |
| icon | 1× | 64x64 | 1 | 0.00 | 0.0693 | 0.014 |
| icon | 1× | 64x64 | 100 | 0.41 | 0.0807 | 0.031 |
| icon | 2× | 128x128 | 1 | 0.02 | 0.0693 | 0.014 |
| icon | 2× | 128x128 | 100 | 1.64 | 0.1023 | 0.032 |
| ui-panel | 1× | 512x256 | 1 | 0.13 | 0.0727 | 0.014 |
| ui-panel | 1× | 512x256 | 100 | 13.11 | 0.2558 | 0.033 |
| ui-panel | 2× | 1024x512 | 1 | 0.52 | 0.0848 | 0.014 |
| ui-panel | 2× | 1024x512 | 100 | 52.43 | 0.7338 | 0.034 |
| character | 1× | 256x256 | 1 | 0.07 | 0.0702 | 0.014 |
| character | 1× | 256x256 | 100 | 6.55 | 0.1435 | 0.033 |
| character | 2× | 512x512 | 1 | 0.26 | 0.0750 | 0.014 |
| character | 2× | 512x512 | 100 | 26.21 | 0.3279 | 0.034 |
| background | 1× | 1920x1080 | 1 | 2.07 | 0.1349 | 0.014 |
| background | 1× | 1920x1080 | 100 | 207.36 | 2.5220 | 0.044 |
| background | 2× | 3840x2160 | 1 | 2.07 | 0.1346 | 0.014 |
| background | 2× | 3840x2160 | 100 | 207.36 | 2.5048 | 0.045 |
| dense | 1× | 1024x1024 | 1 | 1.05 | 0.0978 | 0.014 |
| dense | 1× | 1024x1024 | 100 | 104.86 | 1.0723 | 0.041 |
| dense | 2× | 2048x2048 | 1 | 2.07 | 0.1195 | 0.017 |
| dense | 2× | 2048x2048 | 100 | 207.36 | 1.8700 | 0.044 |

One small sprite already reads about 0.069 ms, so that is the floor of the timed pass on this machine, not the
sprite's own cost. The view render CPU column is the whole `RenderView.Render` call on an otherwise empty scene.
Copies of one texture drew as one batch. bgfx reported 84.5 MB for the ten exported textures, equal to their RGBA8
size with mips.

## Shader and platform implications of a runtime renderer

Facts from this source tree:

- Shaders are compiled for five backends (`tools/compile_shaders.py`: Vulkan SPIR-V, OpenGL 4.30, OpenGL ES 3.10,
  WebGL 2 / ES 3.00, Metal). WebGL gets no compute shaders.
- The scene framebuffer a camera draws sprites into has a `D32F` depth buffer and **no stencil**
  (`RenderView.bf`), and its multisampling follows the anti-aliasing setting.
- The sprite pass is one unlit quad shader pair, already built for all five backends.

What the candidate designs would need (assessment, none was prototyped):

| design | needs | main problem here |
|---|---|---|
| CPU tessellation + triangles | tessellator with correct fill rules and stroke outlines, per-scale geometry cache, edge antialiasing (MSAA or fringe geometry) | edge quality tied to the AA setting; re-tessellation on zoom; translucent strokes need a non-overlapping outline |
| stencil then cover | a stencil format on the shared scene target or a separate target, two passes per shape, MSAA | changes the 3D render targets; draw count grows with shape count and breaks sprite batching |
| compute rasterizer | compute shaders and storage buffers | not available on WebGL, so a second renderer is still needed there |
| curve / distance-field shaders | new shaders per backend, preprocessing into curve buffers or atlases | the D7a styles (joins, caps, miter limit, both fill rules) must be reproduced and kept in parity |

Each would also have to match the editor: `VectorRaster` blends in stored sRGB with integer coverage and is
deterministic, while GPU edges would differ by backend and sample count.

## Authoring guidance and when to revisit

- Export at the largest scale the picture is shown at (range 0.0625 to 16, sides up to 16384). A document has one
  export scale; mips cover smaller sizes.
- Watch memory at high scales: RGBA8 grows with the square of the scale. Compression in builds (the export's
  "Compress in builds" texture option, on by default) is the existing way to reduce it (not measured here).
- Reopen this decision if a game needs continuous deep zoom of the same art, if exported vector art exceeds a
  texture memory budget that scale choice and compression cannot meet, or if drawings must be generated or edited
  at run time. A proposal should first prototype one design on WebGL and Vulkan and compare GPU time and edge
  quality against the tables above.

## Limits

- One machine; no Windows, macOS, mobile or web timings. Software-rendered, integrated and mobile GPUs will differ.
- No runtime vector renderer was prototyped, so its GPU time is not measured; the comparison uses its CPU geometry
  cost and geometry size.
- Debug builds were not timed.
- The image editor re-rasterizes vector layers on every composite, so the 1× composite times are also its Release
  redraw cost for such layers; per-layer caching would be the remedy and is not part of D7.

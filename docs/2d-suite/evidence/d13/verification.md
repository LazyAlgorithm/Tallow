# D13: 2D suite verification

2026-12-01, branch `dev`: revision c71e8f8c plus the D13 changes committed with this file. User documentation:
[guide](../../guide.md).

**Scope.** The builds here were incremental builds over existing build folders. Clean builds and the per-target clean
execution pass are D13a. No target below counts as passed unless it says it ran.

## Hardware and tools

| Item | Value |
| --- | --- |
| CPU | AMD Ryzen 9 7900X, 12 cores / 24 threads |
| GPU | NVIDIA GeForce RTX 3070 8 GB, driver 620.70.06 (an integrated RADV GPU is also present) |
| Memory, disk | 61 GiB RAM; disk about 95% full |
| System | Nobara (Fedora 44), kernel 7.3.4, display `:0` |
| Web | headless Chrome 158 (flatpak), node 22.23.1 |
| Windows | wine 11.22 Staging with the Windows Beef compiler |
| Android | emulator, AVD `TallowTest`, Android 16 x86_64, `-gpu host` |

## Reproduce

```sh
export PATH="$HOME/.dotnet:$PATH" DOTNET_ROOT="$HOME/.dotnet"
./build.sh --config Debug && BeefBuild -workspace=Player -config=Debug -platform=Linux64
./build.sh --config Release
python3 docs/2d-suite/evidence/d13/verify.py  "$PWD" /tmp/d13-verify    # new directory; needs a display
python3 docs/2d-suite/evidence/d13/profile.py "$PWD" /tmp/d13-profile   # new directory; needs a display
```

The exporter reuses an existing `Player/build`, even a stale one: rebuild the player (Debug and Release) after engine
changes. Copy fixtures before running them.

## Linux x64: `verify.py`

`D13 verify RESULT PASS checks=133 failed=[]` on the final engine code (a C# doc comment moved afterwards).

| Group | Covers |
| --- | --- |
| gates | headless render2d, image2d, tilemap (75), tile set (133), tilemap editor (143), sprite asset (95), atlas (121), reference (113), sprite editor (110), animator2d (83), motion2d (103), skeleton2d (210), skin2d (45), animation editor (132), motion editor (269), rig editor (371); quality, day/night, cloud settings and network; `--physics2d-test` ten times (103 passes, 0 failures each) |
| graphics | cloud, streaming, GPU-driven, sky, fog, lit sprite and normal-map render tests |
| tools | checked-in C# manifest equals the dumped one; generated component handles current; atomic save, data version, 2D physics surface (sanitizers), contact probe and stream, motion; D8 texture metadata export |
| scenes | 2D and 3D fixture scenes headless, with their result lines |
| resave | 25 scenes saved three times by the editor: no authored line lost, third save identical to the second; seven mixed scenes reorder component blocks once. Resaved scenes behave the same |
| exports | Linux Debug JIT, packed and loose; D4 and D9 pixel checks; D11 capture identical; clean re-export of three fixtures gives a byte-identical `game.tpak` (reimport) |
| d12 | mixed content 42, render 191, delivery 105 (source, editor Play, packed, loose), network 13; `MixedLifetime` in game and editor |

`MixedLifetime` also ran 20 times on the final build: PASS 267 and the same 78 lines each time.

`test_physics_motion.py` printed `Rapier3D runtime SKIP: no explicit archive supplied`: the optional Rapier **3D**
provider's runtime was not exercised.

## Target matrix

The five projects are `2d-suite-sprite-player`, `2d-skeleton`, `2d-lit-sprites`, `2d-suite-tilemap` and
`2d-suite-mixed`. Pixel counts compare a 960x540 frame with the Linux export: pixels differing by more than 2 in any
channel (and the largest channel difference).

| Target | Build and export | Execution | Pixels vs Linux |
| --- | --- | --- | --- |
| Linux x64, Release JIT | 5/5 | headless and Vulkan, no error lines | 0; mixed 0 (max 1) |
| Linux x64, Release NativeAOT | 5/5, no IL warnings | headless and Vulkan, no error lines | 0; mixed 0 (max 1) |
| Windows x64, Release JIT (**Wine**) | 5/5; engine and player cross-built | headless and screenshot, no error lines | sprite player, skeleton, lit 0; tilemap 2816 (67); mixed 0 (9 pixels differ by 1) |
| Web wasm32 | 5/5 | headless Chrome after "Tap to play", no console errors | sprite player 0 (2); skeleton 94 (162); lit 35343, 234 above 8 (54); tilemap 2816 (67); mixed 90, 35 above 8 (92) |
| Android x86_64 emulator | 5/5 APKs | installed, alive after 30 s, no fatal log lines; frames looked at (touch controls on top) | not compared |
| Android arm64 | player and APKs built | **not run** (no device) | — |
| macOS Intel x64 | **not built** (no host) | **not run** | — |
| iOS device and simulator | **not built** (no Mac/Xcode) | **not run** | — |
| Linux OpenGL | — | `--renderer opengl` started Vulkan without a message: **no OpenGL evidence** (cause not investigated) | — |

- The tilemap difference on Windows and web is the 11 16x16 boxes that do not fall without a 2D physics provider.
- On Windows, web and Android the tilemap and mixed samples log the no-provider warning; their physics checks (`D9a`,
  D12 mixed) print FAIL as expected. They are not passes of those checks.
- The web captures were not analysed further: the lit, skeleton and mixed differences are unexplained beyond a
  different renderer (WebGL 2). Web builds also run without threads, without the Dynamic GI worker and with GPU-driven
  drawing off.
- Android logs OpenGL errors 0x500/0x502 at texture upload from the emulator's validation (`glTexImage2D`,
  `glCompressedTexImage2D`). The frames looked correct; the cause is unverified.
- Windows NativeAOT was not exported.

## Templates, API docs and samples

- `--create` with no flag, `--showcase`, `--firstperson`, `--thirdperson` and `--vehicle`: each created, built its C#
  and ran headless with no errors. There is no 2D project template; the 2D *scene* template is checked by the D5b case
  in `--physics2d-test`. `--sample`, named in a comment in `Launcher/src/Program.bf`, is not handled and creates an
  Empty project (not changed here).
- `tools/generate_api_docs.py --kind csharp` generated 3474 declarations from 64 files, including the 2D types.
- All fixture projects build their C# in `verify.py`.

## Profile

Release, Vulkan, 330-frame stress scenes; frame time is capped by presentation. Taken before the contact ordering fix,
which changes only 3D contact dispatch. All numbers: [profile.md](profile.md).

| Subject | Measured |
| --- | --- |
| Sprite batches, one texture | 1 batch for 100, 1000 and 10000 sprites; CPU gather 0.03, 0.23, 2.04 ms; GPU 0.20, 0.23, 0.41 ms |
| Sprite batches, two textures interleaved | one batch per sprite; GPU 0.55 ms at 10000 |
| Memory | scene textures about 0.67 MiB; process 381–413 MiB |
| 2D physics step | 100 / 400 / 1000 bodies: 0.04 / 0.28 / 0.52 ms |
| Frame animators | 100 / 1000: 0.03 / 0.18 ms |
| Skeletal animators | 10 / 100 / 400: 0.01 / 0.04 / 0.15 ms |
| CPU skinning, 100 characters (24 bones) | 1.4 ms for one camera, 5.6 ms for four |
| CPU skinning, 100 detailed rigs (64 bones) | 7.9 / 15.7 / 31.5 ms for 1 / 2 / 4 cameras, 13 MiB uploaded per camera |
| Image editor peak memory | no image 349 MiB; small document 352 MiB; 2048x2048 reference canvas 434 MiB |
| Document core, reference canvas | peak 155 MiB; 14 undo steps hold 70 MiB |
| Vector export at 4x | icon 5 ms, character 117 ms, 7680x4320 background 1.9 s |

Cost grows with sprites per texture change, and with bones × skeletons × cameras for skinning. The GPU skinning
prototype matched the CPU path pixel for pixel in the benchmark but is not part of the runtime.

## Fixed in D13

| Problem | Fix |
| --- | --- |
| Tools and tests could crash at exit (loader threads still running; simplifier cache used after deletion) | `AssetLoader` and `MeshSimplifier` static teardown |
| wasm32 builds failed on 64-to-32-bit conversions | casts in `ImageDocument.bf`, `SpriteAtlas.bf`, three physics tests |
| Web exports used a stale checked-in C# manifest without the 2D animation, skeleton and world APIs | manifest and generated handle comments refreshed; `verify.py` checks them |
| Builds without a 2D provider logged spurious 2D errors | ownership sync and joint creation skip; one warning per Play |
| Order of 3D contact callbacks between different body pairs varied between runs (solver job order) | `PhysicsRigidContacts` dispatches by body pair, keeping each pair's order; test added |
| No profiler visibility for 2D | markers `Physics2D.Step`, `Animators2D`, `Sprites.Gather`; counters for 2D bodies, sprites, batches, vertices |
| Two summaries on `PhysicsActionError2D`, none on `Rigidbody2D` | comment moved |
| Two fixture scenes had stray lines the editor drops | removed from `Animator2DEvents.tscene` |

## Unsupported combinations

The [support matrix and limits](../../guide.md#support-matrix) list every unsupported format, provider and platform
combination found. None of the platform gaps was fixed here.

## Remaining gaps

- No 2D physics outside Linux x86_64 (Rapier2D). 2D bodies are unsupported over the network.
- Native Windows, macOS Intel, iOS and Android arm64 have no run evidence. Linux OpenGL has none.
- Editors were exercised headless and by captures on Linux only; widgets and mouse input are untested.
- The older 3D-only collector `tn_contacts_collect` (`native/tallow_softbody.cpp`) still orders pairs by job arrival;
  left unchanged to keep its 3D behaviour.
- Not run: `--clod-test`, `--crash-test`, `--daynight-test --full-day`.
- Build caches copied from another checkout broke Android and web configure; they were renamed
  `*.stale-macos-intel` under `build/`. The Android build reused an existing `libffi.a` in `build/android/ffi-*`.

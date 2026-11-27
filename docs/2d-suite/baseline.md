# D1: pinned engine baseline and 2D inventory

Snapshot date: 2026-11-26. Scope is D1 only; proposals below are gaps, not a D2 architecture decision.

## Provenance and isolation

- Source: `/home/zerker24/GitWorktrees/tallow-dev`, branch `dev`, HEAD `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`, four commits ahead of `origin/dev`. Dirty; see [status](evidence/dev-status.txt) and [diff summary](evidence/dev-diff-stat.txt).
- Suite: `/home/zerker24/GitWorktrees/tallow-2d-suite`, branch `feature/2d-suite`. Initially clean, HEAD exactly the reviewed source pin. `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` exited 0. `git worktree list --porcelain` confirms both registrations in the same repository.
- Setup already performed in the prior session: `git -C ~/GitWorktrees/tallow-dev worktree add -b feature/2d-suite ~/GitWorktrees/tallow-2d-suite 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`. Retry verified rather than recreated it.
- Instructions: source checkout's untracked `AGENTS.md` (no suite/ancestor AGENTS found), pinned `ARCHITECTURE.md`. Source was read only. No reset, clean, stash, checkout, or build in dev.
- Refresh these observations before integrating other work. Evidence is a snapshot, not a claim about later dev changes.

## Host and toolchains

Linux x86_64, Nobara/Fedora 44, kernel `7.3.4-202.nobara.fc44.x86_64`; Python 3.14.10; CMake 4.3.0; Ninja 1.13.2; GCC 16.2.1; Clang 22.1.8; Rust/Cargo 1.100.0. BeefBuild resolves to `/home/zerker24/Beef/IDE/dist/BeefBuild`; compiler repository revision and GPU recorded in execution evidence.

System .NET SDKs: 8.0.132, 9.0.122, 10.0.113, 11.0.100-rc.3.26522.148. These do **not** satisfy `global.json`'s released 11.0.100 pin with prereleases disabled. The engine-managed released SDK is installed at `/home/zerker24/.local/share/Tallow/dotnet/11.0.100`. `tools/dotnet_sdk.py` selects it for Python builds. For direct commands:

```sh
export DOTNET_ROOT="$HOME/.local/share/Tallow/dotnet/11.0.100"
export PATH="$DOTNET_ROOT:$PATH"
dotnet --version
```

Native configuration fetches Jolt 5.6.0 through JoltC. Flecs, SDL3, bgfx and other libraries are vendored. Rapier C bindings are optional: `third_party/rapier/VERSION` and `tools/build_rapier.py` pin commit `475caa3ff4646fd9a796b67d14116256f4962bc7` (0.36.1+c.0); archives are ignored and not inherited by a new worktree. No 2D archive is integrated. Rapier README has contradictory historical parallel/serial wording and references `--test-physics-rapier`/`--bench-physics` flags absent from the pinned engine source. Do not count those prose claims as a current runnable test.

## Component and API gap matrix

Paths are relative to the pinned repository. “Missing” means not found in the inspected Engine, Editor and Managed implementation, not an assertion about external branches.

| Area | Verified existing component/API and source | Reuse boundary / 2D gap |
|---|---|---|
| Provider registration | `Engine/src/Physics/PhysicsBackend.bf`: `PhysicsDimension`, `PhysicsBackends.Register/Find/First`, `Selected3D`, nullable `Selected2D`, command overrides; Jolt/JoltLimited/Rapier declare `.Three` | Registry is useful; no `.Two` implementation. `PhysicsBackendWorld` poses, gravity, angular velocities, shapes and queries are Vector3/Quaternion and 3D, so selector alone cannot supply planar physics. |
| Provider availability | `Backends/Jolt/*`, `Backends/Rapier/*`, `native/tallow_physics.cpp`, `native/tallow_rapier.cpp`, native CMake's `TALLOW_RAPIER` archive check and stub | Jolt default; Rapier unavailable without target archive. No Rapier2D/Box2D bridge. Defer provider choice/spike to D3. |
| Project persistence | `Engine/src/Core/ProjectConfig.bf`: default Jolt/empty 2D, setters, load `physics3d`/`physics2d`, save nondefault values to `src/ProjectConfig.tconfig`; `Editor/src/Project/ProjectSettings.bf` dimension-filtered selectors | Reuse selection and config. No round-trip/runtime world evidence yet for 2D. |
| Scene/entity lifecycle | `Scene/Scene.bf`, `GameObject.bf`, `Transform.bf`, `Ecs/World.bf`: one GameObject/entity, Tick/Frame/Replay pipelines; scene owns current `PhysicsWorld` | Dimension-neutral identity and common transform already fit. Add independent 2D world lifetime/schedules and resolve shared transform writers later. |
| Component lifetime | `GameObject.AddComponent`, class components and `ComponentHandle<TData>`; `RigidbodyData/State`, `Rigidbody.SyncAll`, static Collider bodies; `ComponentAvailability` | Reuse activation, pending starts, destruction, provider capability gates. No Rigidbody2D/Collider2D or planar joints. Mixed attachment and teardown untested. |
| Fixed/frame order | `Core/Application.bf`, `Scene.bf`: up to eight accumulated ticks; pending starts, fixed systems, navigation, physics, contacts, network; frame early/update/late, continuations, skinning, destruction | Insert 2D in same ECS world; no independent 2D fixed/contact path. |
| Persistence/prefabs | `SceneSerializer.Save/Load/LoadObjects/Instantiate`, reflected fields, ECS data blocks, saved IDs/reference remapping; `Scene/Prefab.bf` | Reuse these formats, not an alternate scene format. New data needs registered types, stable fields and compatibility tests. |
| Physics gameplay | `Physics/Rigidbody.bf`, `Colliders.bf`, `Joint.bf`; managed `PhysicsComponents.cs`, `PhysicsQueries.cs`, `Collision.cs` | Existing 3D gravity/body types/queries/contact/trigger surface. No typed 2D data, shapes, callbacks or queries. |
| Camera | `Render/Camera.bf`: orthographic projection, half-height `orthographicSize`, viewport/world conversions, viewmodel disabled for ortho; managed generated Camera fields | Extend camera; no dedicated pixels-per-unit, snapping or sprite composition policy. Coordinate convention is left-handed +X right/+Y up/+Z forward. |
| Rendering | `Render/RenderView*.bf`, `MeshRenderer.bf`, `Material.bf`, bgfx; gather/cull/sort; shadow/opaque/depth/decal/water/transparent/viewmodel/effects/tonemap; camera view ranges of 25 from 10 | No SpriteRenderer ECS data, sprite shaders/batching, atlas regions, 2D sorting or 2D lights. Preserve multiple-camera view dependencies and existing fallback/GPU mesh rendering. UI images/model textures are not scene sprites. |
| Textures/import | `Assets/Assets.bf`, `AssetLoader.bf`, `Render/Textures.bf`, `TextureOptions.bf`; `Editor/src/Assets/AssetDatabase.bf`, `Tools/TextureImportInspector.bf` | Existing cache/upload/invalidation, nearest/default filtering, wrap, mipmaps/compression, virtual/full-resolution settings; material texture kinds include normals. No stable sprite IDs, slicing/pivots, sprite atlas or tile metadata. |
| Asset cooking/pack reads | `Assets/AssetPack.bf`, `PackFile.bf`, `Streaming/PageFile.bf`; `Managed/Tallow.Build/Export/{Textures,AssetPack,StreamingCook}.cs` | Preserve loose/packed reads and project-relative references. New sprite/vector/rig formats need cooker and pack-aware runtime loaders. |
| Managed API | `Scripting/CSharpExpose.bf`, `CSharpBindingManifest.bf`, `Managed/Tallow.BindingGen`, `GeneratedNativeApi.cs`, `NativeComponents.Generated.cs`, `Script.cs`, `EcsData.cs`, `EcsSystems.cs` | Reuse GameObject/Component/Script, lifecycle, transform and ECS query surface. Native manifest -> generator -> relink -> runtime version checks. No generated 2D component/query/callback surface; standalone/AOT must follow. |
| Animation | `Engine/src/Animation/{AnimationClip,Animator,AnimatorController,SkinnedMeshRenderer,SkinnedModel,GpuSkinning}.bf`, IK; managed `Animation.cs`; editor Animation/Animator/Rig windows | 3D skeletal clips/controllers/masks/IK exist. No frame clips, Animator2D, 2D bones/weights/constraints or 2D rig cooker/editor verified. |
| Editor | `Panels/{SceneView,GameView,HierarchyPanel,InspectorPanel,ProjectPanel}.bf`, `App/Undo.bf`, modeling texture paint, shader/animation tools | Reuse selection/transform/undo/Inspector/asset workflows. No sprite/tile palette/image layer/vector/normal authoring suite or collider2D handles. Texture painting on models is not a layered 2D document editor. |
| Templates | `ProjectGenerator.bf`: Empty, FirstPerson, ThirdPerson, Vehicle, Showcase; `SceneTemplates.bf`; `Editor/templates` | Templates are 3D. No 2D scene/project component menu/template; preserve original 3D fixtures. |
| Build/export | `tools/build.py`, `Player`, `Managed/Tallow.Build/Export/Exporter.cs`, web/mobile exporters, package scripts and release workflow | Shared toolchain supports listed target paths below. No 2D assets/components in exported players at this pin. |

## Concurrent work snapshot

Read-only `git status --short --branch`, `git diff --stat`, targeted diffs of template/project/Inspector, and `rg -n 'SpriteRenderer|Rigidbody2D|Collider2D|Animator2D|Tilemap|Rapier2D|rapier2d'` over active dev Engine/src, Editor/src and Managed found no concurrent named 2D implementation. Dev is at the same pin, with 45 tracked modified files (812 insertions/252 deletions at snapshot) plus untracked files. This does not inspect other repositories or hidden agent state.

Overlaps requiring later integration review: render/GI/volumetric fog and shader binaries; voxel terrain; project export/background BuildJobs; pack caching and texture compression; Inspector category changes; default templates now add a Lighting folder, moon and fog. Untracked Rapier macOS headers are 3D distribution work, not a 2D provider. No changes were ported; see evidence for exact paths.

## Supported targets and reproducible commands

“Supported” here records advertised/implemented baseline targets, not verified 2D support. D13a must run every retained supported target; unavailable runs are never passes. All commands start at suite root. Restore once, then use quiet no-restore builds for manual .NET compilation:

```sh
./build.sh --config Debug --jobs 8
# Generate bindings through full source build before compiling gameplay.
dotnet restore Managed/Tallow.Build/Tallow.Build.csproj --verbosity quiet
dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet
dotnet restore Managed/Tallow.ManagedRuntime/Tallow.ManagedRuntime.csproj --verbosity quiet
dotnet build Managed/Tallow.ManagedRuntime/Tallow.ManagedRuntime.csproj --no-restore --verbosity quiet
export D1_PROJECT="$PWD/tests/fixtures/2d-suite-baseline"
export D1_TOOL="$PWD/Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll"
dotnet "$D1_TOOL" --project "$D1_PROJECT" --engine-root "$PWD"
./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$D1_PROJECT" --headless --frames 9000
./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$D1_PROJECT" --frames 900 --screenshot /tmp/d1-baseline.png
# Explicit JIT baseline; source builds generate only the host player.
dotnet "$D1_TOOL" export "$D1_PROJECT" --output /tmp/d1-export-linux --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"
/tmp/d1-export-linux/SuiteBaseline3D --game /tmp/d1-export-linux --headless --frames 9000
```

Use a new output directory for each export; do not erase previous evidence. On very fast rendered runs 900 frames may finish before three simulation seconds: increase frames until `D1 RESULT` appears. Headless uses real elapsed time with short frame sleeps, not a fixed duration per frame. Require PASS in output as well as process success. Executable names in exported folders come from the project name; confirm generated layout before launching (see execution results).

| Target | Source/player preparation | Export command after common build (`dotnet "$D1_TOOL" export "$D1_PROJECT" --engine-root "$PWD"`) | Baseline coverage / constraints |
|---|---|---|---|
| Linux x64 | `./build.sh --config Debug`; player auto-builds on host export | append `--platform linux --config Debug --csharp-runtime jit --output /tmp/d1-export-linux` | Development host. Vulkan/OpenGL paths, packed and loose, editor and standalone need separate results. NativeAOT additional coverage later. |
| Windows x64 | x64 VS developer shell, clang-cl, BeefBuild: `python tools/build.py --config Debug`; use Windows paths | append `--platform windows --config Debug --csharp-runtime jit --output <fresh-output>` | Implemented/release target; needs target player and Windows run. Linux NativeAOT cross tools optional via `tools/windows/setup.sh --accept-license` (not run). Wine alone is not native Windows evidence. |
| macOS Intel x64 | Mac with Beef and SDK: native configure/build command in ARCHITECTURE.md, then `python3 tools/package_engine.py --platform macos --folder dist/Tallow-macOS` builds launcher/player | append `--platform macos --config Release --csharp-runtime jit --output <fresh-output>` | Release workflow `macos-15-intel`; unavailable host, no run evidence. Metal/ordinary render checks required. |
| Web wasm32 | `dotnet "$D1_TOOL" web-setup . --engine-pieces`; wasm-tools workload, Emscripten/Beef/native pieces | append `--platform web --output /tmp/d1-export-web` | Implemented/release target; browser-hosted runtime, WebGL fallback (no compute). Serve with `python3 -m http.server 8080 --directory /tmp/d1-export-web`, inspect console and screenshot in browser. No local execution claim. |
| Android arm64 + x86_64 emulator | `tools/android/build_player.sh`; SDK/NDK (CI NDK 30.0.16248370, android-36, build-tools 36.0.0), JDK/platform pack | append `--platform android --output /tmp/d1-export-android` | Implemented mobile pack/export; install generated APK via adb, record device/logcat. No device verification this session. |
| iOS arm64 device; x64/arm64 simulator | Mac/Xcode: `tools/ios/build_player.sh`; platform pack; signing for device | append `--platform ios --ios-simulator --output <fresh-output>` (omit simulator for device) | Implemented export/CI pack; simulator/device and signing unavailable here. No run evidence. |
| macOS Apple silicon | native source/packaging path exists | macOS command above | README explicitly untested; not promoted to supported acceptance target without hardware evidence. |

For macOS native preparation reproduce exactly:

```sh
python3 tools/patch_textedit.py
cmake -S native -B build/native -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++
cmake --build build/native --target tallow_native bgfx bimg bimg_decode bx SDL3-static joltc Jolt enet shaderc texturec tallow_modelsettings tallow_modelconv
python3 tools/package_engine.py --platform macos --folder dist/Tallow-macOS
```

Rapier is an optional 3D provider, not guaranteed on all targets. Build its host archive via `python3 tools/build_rapier.py --platform linux` before native configure if needed; missing archive must leave it unlisted. Do not copy libraries/binaries from dirty dev to manufacture a pinned pass.

## Test matrix and reference fixture

Fixture: `tests/fixtures/2d-suite-baseline`, scene `src/Scenes/Baseline3D.tscene`. It uses builtin cubes, perspective camera, static ground, falling Rigidbody, a thin nonblocking trigger, a parent/child marker, and one C# observer. No external assets. The committed project omits a machine-specific engine path. Launcher discovery may write `engine = <local checkout>` into project.tallow; restore that local metadata change after running, or run a scratch copy. IDs 1–7 are reserved baseline objects; future mixed-scene additions should preserve this original fixture and clone it for comparisons.

| Check | Reproduction and expected observation | Gate/evidence |
|---|---|---|
| Isolation/pin | worktree list, branch, merge-base, dev status/diff fingerprint | D1 mandatory |
| Source build/bindings | full build above; reflected manifest generation + relink; compile runtime | Host baseline prerequisite |
| Gameplay | common tool command compiles fixture and generated registry | Must compile before runtime |
| 3D motion/contact/query | run >=3 simulated seconds; orange cube starts y=3, settles y≈0.5 (0.45–0.55), ground contact; ray from (4,5,0) down hits Ground | `D1 RESULT PASS`, not just exit 0 |
| Trigger/lifecycle | enter then exit Trigger while falling; Start exactly once, Destroy on teardown | Probe reports counters/order; compare on reload later |
| Hierarchy | ChildMarker world (3,1.5,0), local (0,1,0) | Probe checks world position |
| Rendering | perspective orange cube on green floor, blue marker to right; screenshot after settling | Host capture, record backend/GPU; no visual pass from headless alone |
| Editor persistence | open fixture via `--editor --project "$D1_PROJECT"`, play/stop, save/reopen a scratch copy, confirm IDs/components/poses | Pending until observed; D13a reopen original mandatory |
| Standalone packs | export command above, run exported executable, confirm same probe and visuals; repeat with `--loose` to separate pack problems | Record actual path/result; not implied by editor pass |
| Optional 3D Rapier | install archive, rebuild, `--physics3d Rapier` launcher fixture run | Separate provider run, no silent fallback counted as Rapier pass |
| Existing focused tests | launcher `--game --project "$D1_PROJECT" --quality-test`; `--streaming-test`; `--daynight-test`; `--gpu-driven-test` (graphics required) | Source-recognized flags; broader regression coverage pending, not D1 all-platform gate |
| Later mixed-dimension | clone fixture; retain observations and compare both dimensions on same entity/cameras | D2 contract/D12 implementation, not started |

D6 reference canvas: 2048×2048 RGBA8, four visible raster layers (64 MiB raw layer pixels), one undo stroke per layer, one hidden vector layer; measure process peak RSS, document reopen and export pixel equality on this same host. This is a future measurement workload, not a D1 memory claim.

## Execution record

See [execution evidence](evidence/execution.md) for command outcomes, toolchain details and actual observations. Host source build, fixture simulation, Vulkan rendering, packed/loose Linux exports and quality tests passed. D1 exit criteria are met; unrun checks stay pending for later milestones.

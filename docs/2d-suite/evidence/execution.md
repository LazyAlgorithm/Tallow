# D1 verification, 2026-11-26

Working directory for relative commands: `/home/zerker24/GitWorktrees/tallow-2d-suite`.
Host toolchain/GPU: [toolchains.txt](toolchains.txt). Baseline pin: `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`.

| Command | Outcome |
|---|---|
| `git status --short --branch`, `git rev-parse HEAD`, `git worktree list --porcelain`, `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD` | clean feature/2d-suite at exact pin; registered suite worktree; ancestry exit 0 |
| `git -C ../tallow-dev status --short --branch`, `rev-parse HEAD`, `diff --stat`; targeted `git diff --` project/templates/Inspector | dirty dev at same pin, ahead 4; evidence saved; no concurrent named 2D components found by rg over Engine/src, Editor/src, Managed |
| `./build.sh --config Debug --jobs 8` | exit 0; native dependencies, shaders, license generation, Beef launcher, manifest, managed/native bindings, relink, managed runtime, language service built. Existing compiler warnings. Rapier archive absent so Jolt only. See source-build-summary.txt; raw log `/tmp/tallow-d1-build.log`. No tracked engine source or shader changes from build. |
| `dotnet restore Managed/Tallow.Build/Tallow.Build.csproj --verbosity quiet` then `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` using engine SDK | exit 0, zero warnings/errors; managed-build.txt |
| `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$PWD/tests/fixtures/2d-suite-baseline" --engine-root "$PWD"` | final exit 0, one managed component, no editable fields; fixture-build.txt |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000` | exit 0, D1 RESULT PASS, orderly Destroy; launcher-headless.txt |
| same launcher/game/project with `--frames 1800 --screenshot /tmp/d1-baseline.png` | exit 0; Vulkan, GPU-driven on, 1600×900; D1 RESULT PASS and Destroy; launcher-vulkan.txt/png |
| `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/d1-export-linux --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | final exit 0; host player auto-built, .NET 11.0.0 bundled, game.tpak produced; export-packed.txt |
| `/tmp/d1-export-linux/SuiteBaseline3D --game /tmp/d1-export-linux --headless --frames 9000` | exit 0, D1 RESULT PASS and Destroy; player-packed-headless.txt |
| same packaged executable/game with `--frames 360 --screenshot /tmp/d1-player.png` | exit 0; Vulkan 960×540, D1 RESULT PASS and Destroy; player-packed-vulkan.txt/png |
| same export command with `--loose --output /tmp/d1-export-linux-loose` | exit 0; loose export produced, export-loose.txt |
| `/tmp/d1-export-linux-loose/SuiteBaseline3D --game /tmp/d1-export-linux-loose --headless --frames 9000` | exit 0, D1 RESULT PASS and Destroy; player-loose-headless.txt |
| launcher/game/project with `--quality-test` | exit 0, quality-test: passed, quality.txt |
| `git diff --check`; final dev status equality and SHA-256 of `git diff --binary` | passed; dev-preservation.txt |

Observed behavior in all passing fixture runs: Start at y=3.0000; Trigger enter then exit; collision with Ground; after three simulated seconds y=0.4800, contact/enter/exit/ray/hierarchy all True, starts=1. Physics uses default project-selected Jolt. Both inspected screenshots show the orange cube resting on the green floor and the blue parented marker above/right. The source launcher uses 1600×900 while the exported player honors project 960×540; compare scene content/proportions, not identical image pixels. Headless PASS validates simulation, not rendering.

Initial attempts retained as diagnosis: gameplay compilation before the source build generated bindings failed with missing generated CSharp API symbols; resolved by completing the documented build, no engine patch. First probe compilation used `PhysicsHit.GameObject` (incorrect); changed to nullable `HitObject` after reading the declaration. An early launch consequently rejected a missing gameplay assembly. First export hit that same probe compile error; retry succeeded. An 1800-frame headless run ended after contacts but before the three-second probe; increased to 9000. These attempts are not passes. None required a baseline engine change.

Remaining tests/limits: editor interactive play/stop and save/reopen, prefab round-trip, alternate 3D provider, OpenGL/fallback renderer, NativeAOT, web/browser, Windows, macOS, Android and iOS execution were not verified. No 2D implementation tested or claimed. D13a remains open for supported target execution and original fixture reopen. D1 inventory, host build/export and recorded 3D fixture behavior are complete independently of those later gates.

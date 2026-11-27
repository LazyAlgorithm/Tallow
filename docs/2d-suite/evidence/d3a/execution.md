# D3a verification — 2026-11-26

Working directory: `/home/zerker24/GitWorktrees/tallow-2d-suite`, branch
`feature/2d-suite`, starting clean at D3 `1f15a02f0636ac5926ef2fb3185cc3672b24792b`.
Reviewed engine pin `5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor.
Read Desktop roadmap, source checkout AGENTS.md, suite ARCHITECTURE.md, D2
architecture and D3 provider selection/evidence before edits. Worktree already
registered; no setup writes required. No subsequent checklist item started.

Host is the D1 Linux x64/Ryzen 9 7900X/RTX 3070 setup. Rust 1.100.0
`0ef1bc386059596dada8fb65b50425aab2ea637a`, LLVM 23.1.5; Clang sanitizer compiler
22.1.8; C++ GCC 16.2.1. Existing Beef compiler/toolchain unchanged.
Provider pin `475caa3ff4646fd9a796b67d14116256f4962bc7`, existing binding-only
refresh patch, f32, enhanced-determinism, default four-lane SIMD, parallel OFF.
The production dependency lock matches the tested D3 lock (SHA-256
`aa644000d9f5278087badbab5edf76c0081a1bc64408c4048dea3481f90ca9fc`).
Built archive SHA-256 `743e2553f105348e20dbd5d27f342942447ed3346aba5adedf4bd6e94dc3540a`.
No archive, generated C headers or binary committed.

Final commands below passed (exit 0); long commands redirect logs to the linked
files (trailing whitespace normalized). For managed commands, `dotnet` is
`/home/zerker24/.local/share/Tallow/dotnet/11.0.100/dotnet`.

| Command | Observed result / raw evidence |
|---|---|
| `git status --short --branch`; `git rev-parse HEAD`; `git worktree list --porcelain`; `git merge-base --is-ancestor 5ff2f023 HEAD` | clean registered suite, correct branch/pin ancestry |
| `python3 tools/build_rapier2d.py --source /home/zerker24/rapier-src` | isolated source clone/build, locked Cargo, generated archive/headers/notices; [provider-build.txt](provider-build.txt). Repeated after adding actual-toolchain notice collection; incremental Cargo success. Existing upstream unused-patch warning, no failure. |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | native, Beef, reflected manifest/binding generation/relink, managed runtime and language service passed; [engine-build.txt](engine-build.txt). Shipped D1 shaders reused. Existing Beef warnings and managed SYSLIB0050 warning; no compile/runtime bug fix attempts needed. |
| `cmake -S native -B build/native -G Ninja -DCMAKE_BUILD_TYPE=Release`; `cmake --build build/native --target tallow_native -j 8`; `BeefBuild -workspace="$PWD" -config=Debug -platform=Linux64 -verbosity=minimal` | final source builds after scene transition test/selector improvements/source-local Rapier macros; [native-final.txt](native-final.txt), [beef-final.txt](beef-final.txt) |
| `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | zero warnings/errors; [managed-build.txt](managed-build.txt) |
| `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll --project "$PWD/tests/fixtures/2d-suite-baseline" --engine-root "$PWD"` | managed baseline probe compiled, one component; [game-build.txt](game-build.txt) |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [scene-test.txt](scene-test.txt): D3a RESULT PASS; intentional Missing2D error exercises availability handling |
| Clang ASan/UBSan production bridge command below | [native-sanitize.txt](native-sanitize.txt): 100 independent world pairs, no address/undefined/leak report; Rust archive uninstrumented |
| Native stub command below | [native-stub.txt](native-stub.txt): all ABI symbols link, availability false, fail safely with initialized outputs |
| `c++ -std=c++20 -DRAPIER_STATIC -DRAPIER_DIM3 -DRAPIER_F32 -Ithird_party/rapier2d/prebuilt/linux-x86_64/include -fsyntax-only native/tallow_rapier.cpp` | existing 3D bridge compiles against the same pinned C headers with its own dimension flags; no output. Rapier3D archive/runtime absent, not claimed tested. |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --frames 9000` | [baseline-headless.txt](baseline-headless.txt): D1 RESULT PASS, Destroy |
| same launcher/game/project with `--frames 360 --screenshot /tmp/d3a-baseline.png` | [baseline-vulkan.txt](baseline-vulkan.txt): D1 RESULT PASS; [inspected image](baseline-vulkan.png) shows orange settled cube, green floor and blue parented marker, matching D1 composition |
| `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | explicitly rebuilt source player (export reuses existing player binaries); [player-build.txt](player-build.txt) |
| `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/d3a-export-linux --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD" --replace` | packed Linux player exported; [export-packed.txt](export-packed.txt). Initial export passed. A repeat without `--replace` was refused with exit 2 to preserve the existing output; final repeat used `--replace` after the final test assertion/source rebuild. |
| `/tmp/d3a-export-linux/SuiteBaseline3D --game /tmp/d3a-export-linux --headless --physics2d-test` | [player-packed-2d-test.txt](player-packed-2d-test.txt): D3a RESULT PASS proves provider and native Rust symbols survive player packaging |
| same packed player with `--headless --frames 9000` | [player-packed-headless.txt](player-packed-headless.txt): unchanged D1 RESULT PASS and Destroy |
| `cmp THIRD_PARTY_LICENSES.txt /tmp/d3a-export-linux/THIRD_PARTY_LICENSES.txt` | exact exported license aggregate, including linked Rapier2D dependencies and actual Rust runtime notices |
| `python3 -m py_compile tools/build_rapier2d.py tools/make_licenses.py`; local Markdown-link validation; `git diff --check`; staged diff review; `git diff --cached --check` | passed |

Production bridge sanitizer command (from suite root):

```sh
clang++ -std=c++20 -O1 -g -Wall -Wextra -Werror \
  -fsanitize=address,undefined -fno-omit-frame-pointer \
  -DTALLOW_RAPIER2D -DRAPIER_STATIC -DRAPIER_DIM2 -DRAPIER_F32 \
  -Inative -Ithird_party/rapier2d/prebuilt/linux-x86_64/include \
  native/tallow_physics2d.cpp tests/physics2d/native.cpp \
  third_party/rapier2d/prebuilt/linux-x86_64/librapier2d_ffi.a \
  -ldl -lpthread -lm -o build/rapier2d/native-sanitize
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 \
  build/rapier2d/native-sanitize
c++ -std=c++20 -Wall -Wextra -Werror -Inative \
  native/tallow_physics2d.cpp tests/physics2d/stub.cpp -o build/rapier2d/native-stub
build/rapier2d/native-stub
```

Scene assertions cover actual Flecs fixed ticks (y=1.763532 at tick 30,
y=0.249930 at tick 240), floor contact, one trigger enter/exit, sensor-filtered ray,
independent scene gravity (peer stays y=7), disk project setting round-trip,
empty/explicit missing provider and CLI override behavior, safe query refresh
before/after late insertion, rejected premature full contact refresh, late body
fall, invalid/deleted/cross-world handles, repeat stop, restart, real SceneManager
stop/load/start, Clear while playing and 20 destructor-while-playing reload cycles.
Native tests additionally check invalid inputs and post-solve kinematic follower
contact/query refresh without a second integration. This is world integration
coverage; no ECS Rigidbody2D/Collider2D authoring or managed callbacks are asserted.

3D baseline observed in launcher headless/Vulkan and packed headless player:
Start y=3, trigger enter then exit, Ground contact, settled y=0.4800, ray/hierarchy
true, one Start and orderly Destroy. Baseline tracked assets/scripts/config are
unchanged. Launcher automatically adds its local `engine` path to project.tallow;
removed only that generated line after all source launches, restoring exact HEAD
bytes. No untracked/generated game builds committed.

Preservation: dev remains dirty `dev`, ahead 4 at reviewed pin; repeated status
matches D1 and tracked `git diff --binary --no-ext-diff | sha256sum` remains
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
Rapier source remains at its pin with the same four dirty binding files and
untracked `tallow-wip/`. Source/compiler worktrees untouched.

Limits: Linux x64 only, other targets intentionally unlisted. Interactive editor
selector clicks/play-stop were not run; backing registry/setters/serialization
and actual scene lifetime paths passed. Full optional-Rapier3D runtime,
combined Rapier2D+Rapier3D archive linking, no-archive *engine* run (native stub
was run), loose export, NativeAOT and other platforms were not run. Full 2D
ECS surface, ownership/parenting, typed callbacks, joints/filter/material/debug
surface, network replay and determinism remain D3b/c or later gates. D13a
remains open. D3a's specific exit criteria pass independently of those gates.

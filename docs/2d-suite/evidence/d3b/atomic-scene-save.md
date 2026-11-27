# D3b checkpoint: atomic scene and prefab document replacement

Verified portion, 2026-11-27. **D3b remains open.** Resumes the
[scene-format checkpoint](scene-format.md) at local commit
`b9ef52fc5124af2666b75f9ba2857c94ffd809d8` on clean registered
`feature/2d-suite`. Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and prior
checkpoint. No setup needed; source worktrees remain intact.

## Change

Before persisting new shared physics ownership semantics, scene and prefab saves
now replace their individual documents atomically. `SceneDocumentFile` calls
`native/tallow_atomic_file.c`: create an exclusive temporary beside the destination,
write all UTF-8 bytes without newline/BOM conversion, flush the file, close it and
replace the destination with a single OS rename. Never delete or truncate the
original first. On a reported failure, remove the temporary and retain the original;
a killed process can leave an identifiable unique `.tallow-save-*` sibling for
manual inspection, while readers continue to see the original document. Saving a
new document follows the same path. POSIX preserves ordinary permission bits of
existing destinations; new files are private (0600). Other metadata is not copied.
Windows uses UTF-8-to-UTF-16 paths, exclusive CreateFileW, FlushFileBuffers and
MoveFileExW with replacement; only Linux has executed evidence in this checkpoint.

Scene.Path changes only after successful replacement. Prefab cache contents are
freed and invalidated only after success (previously Clear discarded owned pointers
before the write). Both existing format preflights still run before serialization.
An embedded NUL in the managed engine path is refused before entering the native
API, with a printable diagnostic. No public managed API or generated ABI change.

This is a **single-file** atomicity guarantee, not power-loss durability: directory
metadata is not fsynced. Concurrent saves have last-successful-rename semantics;
no conflict detection, cross-process locking or protection against another process
changing the format after preflight is claimed. A replaced symlink is replaced as
a directory entry, not followed for writing. Streamed scene main files use this
helper, but their cell/stand-in writes remain the existing separate, nontransactional
operations. A streamed-world failure can still modify cells even if its main-file
save fails. Atomic streamed-world transactions and their error propagation remain
required; this checkpoint does not close the D2 persistence prerequisite.

No authored ECS physics components, owner field, shared pose coordinator,
Transform writes, contact dispatch or D3c callbacks were added.

## Verification

Linux x64 Debug/JIT packed only. Commands run from the suite root unless stated.
Raw log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended checkpoint/registered branch/ancestry PASS |
| `python3 tools/test_atomic_scene_save.py` | [Native tests](atomic-scene-save/native-test.txt) PASS, C11 warnings-as-errors |
| `python3 tools/test_atomic_scene_save.py --sanitize` | [Clang ASan/UBSan/leak tests](atomic-scene-save/native-sanitize.txt) PASS; new native implementation fully instrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial](atomic-scene-save/engine-build.txt) and [final](atomic-scene-save/engine-build-final.txt) full builds PASS; 731 regenerated bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](atomic-scene-save/scene-test.txt) PASS, including atomic-scene-save, scene-format and all prior D3b/D3a gates |
| Same launcher/project with `--headless --frames 9000` | [Unchanged D1 baseline](atomic-scene-save/baseline-headless.txt) PASS, y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](atomic-scene-save/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](atomic-scene-save/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](atomic-scene-save/export-packed.txt) PASS; [exact destination](atomic-scene-save/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](atomic-scene-save/packed-scene-test.txt) PASS |
| In export: `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](atomic-scene-save/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions; source/whitespace/link review; all tracked baseline fixture bytes; source dev fingerprint and baseline ancestry | PASS; [verification](atomic-scene-save/verification.txt) |

Native tests inject failure or process interruption during a partial write, before
flush and before rename after close. Original bytes remain unchanged in all cases;
interrupted creation never publishes a destination. Reported failures clean their
temporaries; interrupted processes leave one unique temporary. Additional tests
cover actual missing-parent and directory-destination OS failures, UTF-8 filenames,
permission retention, successful create/replace, invalid API inputs and twelve
concurrent writers with a racing reader that must always see complete bytes.
The injection seam is compiled only into the standalone native test binary, not
the engine; no runtime environment variable can activate it. Flush failure is
simulated at its boundary; no real disk-full or power-loss test is claimed.

Real serializer tests create/replace/reopen scenes and prefabs, verify new transforms,
prime and refresh prefab cache, retain scene bytes/path on failed creation, report
prefab failure, write an empty file exactly and refuse an embedded NUL without
changing original bytes. Existing format refusal/persistence tests also rerun.
One diagnostic-only correction avoids emitting the invalid path's NUL into logs;
both builds and runtime iterations passed. No compiler/runtime failure fixes were
needed. Expected format, missing-component, failed-save and Missing2D diagnostics
remain. Rapier3D runtime tests explicitly SKIP because its archive is absent.

## Exact remaining work

1. Finish D2 persistence gates before persisting owner semantics: transactional
   streamed-world saves (loaded/held/unloaded cells, Save As copies, stand-ins,
   failure propagation and in-memory folder/membership rollback), project/export
   minimum-engine metadata and launcher/tool refusal, ordered shared migrations.
   Unknown future minors remain refused; do not claim lossless future-minor edits.
   Verify interruption of streamed saves, then owner field default/validation and
   scene/prefab/hot-reload round trips. Single-file power-loss durability is not
   established; preserve that limitation or add directory synchronization policy.
2. Dedicated ECS Rigidbody2D/Collider2D/joint authoring/lifecycle on ordinary
   GameObjects beside 3D components: typed registration, enable/structural handling,
   validation, body/object mapping, filters/layers and common managed patterns.
   Existing planar fixtures still create bodies at the provider seam.
3. Install Scene capture/prepare/solve/readback/final follower refresh/single pose
   commit. Preserve authority on provider failure; acknowledge committed Transform
   versions, queue late/ancestor edits, reset interpolation/rollback on owner and
   effective-motion changes. Scene still solves worlds separately; TransformData
   still has no owner policy.
4. Finish listener validation/material policy, boundary-persistent recontact
   provenance if required, Rapier3D support or explicit mixed-owner rejection,
   provider-failure recovery. Capture old/new follower endpoints, wake nonsensor
   peers, invalidate caches and refresh final contacts/queries without another solve.
5. Apply follower types/targets each tick; test same-GameObject dual bodies with
   both owners, velocity-retaining teleports, parenting/reparenting, moving/singular/
   sheared ancestors, residual tilt/off-plane pose, transitions and joint limits.
6. Map final contacts to authored GameObjects; complete common-pattern managed
   actions/queries in degrees, diagnostics/debug draw, regenerated bindings and all
   listed authored-feature conformance gates. Verify project persistence/reload and
   standalone mixed-world delivery. D3c callback dispatch remains separate.

No full authored D3b conformance, owner/body persistence, interactive editor, loose
export, NativeAOT, replay/networking, combined real Rapier3D or non-Linux pass is
claimed. Full supported build/execution matrix stays at D13a. D3b is unchecked;
no other item started. Finish full binding generation before compiling Player.

# D3b checkpoint: shared scene/prefab format preflight

Verified portion, 2026-11-27. **D3b remains open.** Resumes the
[destroyed-transient checkpoint](destroyed-transient.md) at local commit
`f6b4ee7759b8aac3abf7f6c1ea557e9709e3b382` on clean registered
`feature/2d-suite`. Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` ancestry verified. Read the Desktop
roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2 contract and prior
checkpoint. No worktree setup needed; source worktrees remain intact.

## Change

This implements the shared format-header prerequisite before persisting physics
ownership. `SceneFormat` scans the complete document before any scene mutation.
Missing headers mean schema zero; `format 1 0` is accepted. Malformed, duplicate,
overflowing, unsupported-major and unsupported-minor headers are refused.
Whitespace/CRLF and a retained UTF-8 BOM cannot bypass the gate. Unknown future
minor versions are refused entirely: arbitrary known-component unknown fields
cannot yet be preserved, so editable loading would risk data loss.

Scene retains the highest accepted format imported into it. Full replacement
and Clear reset that metadata; additive/prefab/undo/streaming imports retain it.
Scene, prefab, additive-group and streaming/object-fragment saves emit a single
header when needed, including multiple object trees appended into one buffer.
Unversioned legacy content still saves without a header. Importing versioned
objects conservatively upgrades the destination document on its next save;
unloading those objects does not downgrade it. No bulk conversion occurs.

LoadFromFile now returns failure on format refusal without changing its path.
Pending scene switches validate before stopping play/networking; async loads
fail before activation. Additive refusal creates no empty group. Prefab
instantiation and environment-only/streamed-object loads share the gate. Editor
scene/prefab opens preflight before leaving the current stage/play state.
Scene/prefab file saves also inspect an existing destination before callbacks,
streaming writes or overwriting it, protecting rejected future documents from a
subsequent Save As. The standalone startup path propagates failed scene loads.

Only the format envelope is added: no new shared Transform field or authored
physics data is persisted. Schema 1.0 currently carries the existing object
grammar. Atomic replacement, minimum-engine metadata, transactional validation
of the full body grammar and future-minor preservation remain pending. Old
engines ignore unknown headers and are unsupported for writing versioned files;
the project/launcher minimum-engine gate is still required before new semantics
ship. Rejection is transactional for this preflight, not a claim that every
legacy parsing error or streamed-world I/O failure is transactional.

No pose coordinator, new ECS physics authoring, Transform writes, public managed
API or D3c callback dispatch is added.

## Verification

Linux x64 Debug/JIT packed only. Commands run from the suite root unless stated.
Raw log trailing whitespace is normalized.

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -4 --oneline`; `git worktree list --porcelain`; baseline `git merge-base --is-ancestor` | Clean intended checkpoint/registered branch/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Initial diagnostic](scene-format/engine-build.txt): Beef rejects declarations inside short-circuit conditions. Split those conditions; [final full build](scene-format/engine-build-final.txt) PASS, including final expanded tests, 731 regenerated bindings, ABI `7d53a43cda9c2060`, no generated API diff |
| `build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Final host gates](scene-format/scene-test.txt) PASS: new scene-format and all prior D3b/D3a gates |
| Same launcher/project with `--headless --frames 9000` | [Original D1 baseline](scene-format/baseline-headless.txt) PASS; y=0.4800, Ground contact, trigger enter/exit, ray/hierarchy, Start once, Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](scene-format/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](scene-format/exporter-build.txt) PASS; SDK selected by importing existing tools/dotnet_sdk.py |
| Engine SDK `dotnet Managed/Tallow.Build/bin/Debug/net11.0/Tallow.Build.dll export "$PWD/tests/fixtures/2d-suite-baseline" --output /tmp/tallow-d3b-scene-format-qeto277t/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Fresh packed export](scene-format/export-packed.txt) PASS; [destination](scene-format/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test` | [Packed gates](scene-format/packed-scene-test.txt) PASS |
| In export: `./SuiteBaseline3D --headless --frames 9000` | [Packed baseline](scene-format/packed-baseline.txt) PASS |
| Explicit PASS/no-FAIL/no-exception assertions; diff/whitespace/link review; all tracked baseline fixture bytes; dev fingerprint and baseline ancestry | PASS; [verification](scene-format/verification.txt) |

The real serializer tests cover schema-zero and schema-one scene save/reopen,
actual file and prefab persistence, hierarchy/IDs/off-plane position/scale,
existing unknown-component block retention, prefab ID remapping, valid synchronous
and async additive imports, group/streaming/undo fragments, single-header
composition, replacement and Clear. Refusal tests exercise major/minor/malformed/
duplicate/BOM-prefixed declarations through every engine load path above,
including late declarations after object lines. They assert unchanged serialized
scene bytes, object identity, path, caller output list, play state, both physics
world instances and rejected file bytes; both save entry points refuse those
destinations. Async tests drive the real Read/Step state machine synchronously;
thread scheduling is not under test. Editor guards compile in the full build;
interactive editor behavior is not claimed.

One targeted compiler correction; no runtime fixes were needed. Expected format
refusal, unknown-component and Missing2D diagnostics remain. Rapier3D runtime
gates explicitly SKIP because its archive is absent. Native sanitizers were not
repeated for Beef-only changes; no native code or ABI changed.

## Exact remaining work

1. Dedicated ECS Rigidbody2D/Collider2D/joint authoring/lifecycle on ordinary
   GameObjects beside 3D components: typed registration, enable/structural
   handling, validation, body/object mapping, filters/layers and managed patterns.
   Current planar fixtures still create bodies at the provider seam.
2. Finish D2 persistence prerequisites: atomic saves (including prefab and
   streamed documents), project/export minimum-engine metadata and launcher gate,
   and ordered shared migrations. Unknown future minors are currently refused;
   do not claim lossless future-minor editing. Persist Transform owner policy
   only after these gates, with explicit defaults, malformed-field validation,
   scene/prefab/hot-reload round trips and interrupted-save evidence.
3. Install Scene prepare/capture/solve/readback/final follower refresh/single pose
   commit. Preserve authority on provider failure; acknowledge committed
   Transform versions, queue late/ancestor edits, reset interpolation/rollback on
   owner/effective-motion changes. Scene still solves worlds separately and
   TransformData has no owner policy.
4. Finish listener validation/material policy, boundary-persistent recontact
   provenance if required, Rapier3D support or explicit mixed-owner rejection,
   and provider-failure recovery. Capture old/new follower endpoint snapshots,
   wake nonsensor peers, invalidate caches and refresh final contacts/queries
   without a second solve. Existing all-rigid scans have no performance guarantee.
5. Apply follower types/targets every tick; test actual same-GameObject dual
   bodies with both owners, velocity-retaining teleports, parenting/reparenting,
   moving/singular/sheared ancestors, residual tilt, off-plane preservation,
   effective-motion changes and joint limitations.
6. Map final planar contacts to authored GameObjects; finish common-pattern public
   managed actions/queries in degrees, diagnostics/debug draw, regenerated
   bindings and every listed authored-feature conformance gate. Verify project,
   scene/prefab migration/reload/persistence and standalone mixed-world delivery.
   D3c callback dispatch stays separate.

No complete authored D3b conformance, persisted owner/body settings, interactive
editor, loose export, NativeAOT, replay/networking, combined real Rapier3D engine
or non-Linux pass is claimed. Full supported build/execution matrix remains at
D13a. D3b stays unchecked; no other checklist item started.

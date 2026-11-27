# D3b checkpoint: live material combine rules

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `2dcfff74f5e00c68a794ea5fa04905e9de22a8d1` after reading
the Desktop roadmap, source AGENTS.md, suite ARCHITECTURE.md, accepted D2
contract, [sleep-policy checkpoint](live-sleep-policy.md) and persistence
prerequisites in [source changes](source-changes.md). Reviewed baseline
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896` remains an ancestor. No setup needed.

## Change

`PhysicsWorld2D.SetFrictionCombine/SetRestitutionCombine` and the Beef/native
adapters independently select Average, Minimum, Multiply or Maximum. The shared
`PhysicsMaterialCombine` enum has no dimension suffix. A pair uses the higher
priority rule: Maximum > Multiply > Minimum > Average. Creation still defaults
to Average; existing descriptors and ABI layouts are unchanged. Live coefficient
edits retain configured rules. Rule edits retain coefficients, body/collider/
joint identity, pose, velocities, queued forces/targets and ordered events.
Same-value calls preserve sleep. Changed rules update cached material contacts
and wake existing contact peers at the next solve, through the **existing**
isolated material-cache provider patch. No new provider patch or external source
edit. Invalid enum values, zero/stale/foreign IDs and provider failures return
false; unavailable-provider stubs fail safely. Main thread between solves only.

This is an internal provider surface. No authored component, serialized field,
minimum revision, shared-pose coordinator, public managed API or D3c callback
was added. Material assets/authoring, creation-time authored settings and
synchronization remain pending. Whole-world persistence prerequisites remain
open; this checkpoint introduces no persistence semantics.

## Verification

Linux x64 Debug/JIT packed only. Commands from suite root unless stated.
Raw logs: [combine-rules/](combine-rules/).

| Command | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-baseline `git merge-base --is-ancestor` | Clean intended checkpoint, registration and ancestry PASS |
| `python3 tools/test_physics2d_surface.py` | [Native](combine-rules/native-test.txt) PASS all fixtures, GCC C++20 warnings-as-errors |
| Same with `--sanitize` | [ASan/UBSan/leaks](combine-rules/native-sanitize.txt) PASS, Rust archive uninstrumented |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Full build](combine-rules/engine-build.txt) PASS first build, regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060` and no generated API diff |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host](combine-rules/scene-test.txt) PASS new combine-rule and prior corresponding D3b/D3a gates |
| Same launcher/project `--headless --frames 9000` | [D1 baseline](combine-rules/baseline-headless.txt) PASS |
| After generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player](combine-rules/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter](combine-rules/exporter-build.txt) PASS, SDK selected by tools/dotnet_sdk.py |
| Engine SDK exporter `export <isolated-tracked-baseline-copy> --output <fresh-temp>/export --platform linux --config Debug --csharp-runtime jit --engine-root "$PWD"` | [Packed export](combine-rules/export-packed.txt) PASS; [exact command](combine-rules/export-command.txt), [destination](combine-rules/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](combine-rules/packed-scene-test.txt) and [baseline](combine-rules/packed-baseline.txt) PASS |
| C11 header include with warnings-as-errors; Python syntax | [Header](combine-rules/c-header.txt) and [verification](combine-rules/verification.txt) PASS |
| Explicit gates, baseline/source preservation, ancestry, links and whitespace | [Verification](combine-rules/verification.txt) PASS |

Native tests measure actual friction deceleration and rebound against all 16
rule pairings in both orders, with unequal coefficients distinguishing all four
operations. They edit cached sleeping contacts, verify unchanged pairs publish
no spurious transitions, demonstrate independent friction/restitution rules and
coefficient edits retaining rules, and exercise no-op sleeping synchronization
and changed-rule peer waking. Additional checks cover all three motion types,
sensors, retained pose/status/events, query identity/layers, queued force and
velocity retention, joint lifetime, refresh, invalid enum boundaries, null/zero/
stale/foreign IDs, independent worlds, slot reuse and teardown. No all-shape or
compound-material conformance is claimed. Beef repeats the 16 numerical friction/
rebound pairings through the adapter plus no-op sleep/events, validation,
isolation and teardown.

Host/packed D1 tests retain y=0.4800, Ground contact, trigger Enter/Exit,
ray/hierarchy, Start once and Destroy. Existing warnings and expected refusal
diagnostics remain. Actual combined Rapier3D runtime gates SKIP (archive not
linked). Authored-feature/shared-body conformance, interactive editor, new loose
export, NativeAOT, replay/networking and non-Linux execution remain unverified.
Existing project round-trip gates pass; authored planar persistence is not
implemented. Full supported build/execution matrix stays D13a.

## Exact remaining work

1. Persistence prerequisites in [source changes](source-changes.md): immutable
   whole-world document/stand-in preparation, staging/publication, complete
   rollback/crash recovery/cleanup, emptied-cell deletion, failed restoration,
   termination and external-writer races; actual asset-dependent completion;
   immediate preview invalidation, offline reassignment and global cross-cell/
   orphan handling; minimum-revision activation, transactional project metadata,
   selected-engine/player compatibility and ordered/idempotent migrations.
2. Dedicated Rigidbody2D/Collider2D/Joint2D ECS configuration/runtime data beside
   3D on ordinary GameObjects, shared registration/query/lifecycle/validation,
   layers/body mapping, material assets, authored joints and complete scene/
   prefab/project persistence. Wire completed live filters/material coefficients/
   combine rules/gravity/damping/CCD/rotation locking/mass/sleep policy into
   authored synchronization. Compound mass and per-collider materials remain.
3. Persist Transform ownership and implement Scene capture/prepare/solve/readback/
   follower-refresh/single-commit orchestration. TransformData still has no owner
   policy; Scene still solves worlds separately. Resolve follower listener/
   material/recontact/waking/recovery and action authority, plus Rapier3D support
   or explicit mixed-owner rejection. Surface provider full-CCD limitations.
4. Managed component/action/query APIs, degree conversion and regenerated bindings;
   full authored-feature host/standalone conformance for every listed D3b feature,
   same-GameObject teleport/parent/off-plane/owner-transition/follower-joint tests,
   dimension-local contacts/queries, debug draw and error reporting. Provider
   tests do not replace these gates. Keep D3c callback dispatch separate.

Do not repeat completed live combine-rule/sleep-policy/mass/rotation-lock/CCD/
damping/gravity/material-coefficient/filter work or previously verified streaming
fixes. Full binding generation precedes Player compilation. D3b stays unchecked
with identical wording; no other item started.

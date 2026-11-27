# D3b checkpoint: transactional planar contact validation

Verified portion, 2026-11-27. **D3b remains open.** Resumed clean registered
`feature/2d-suite` at `478824554ffdc8d1fb2445aee12d213ed4076b60`, with reviewed-pin
ancestry verified. Read the Desktop roadmap, source AGENTS.md, suite
ARCHITECTURE.md, accepted D2 contract, [contact assignments](contact-assignments.md)
and [persistence prerequisites](source-changes.md).

## Change and boundary

The planar reconciler previously accepted arbitrary provider payloads, including
zero/self body pairs, invalid flags, nonfinite geometry and negative/nonfinite
impulses. It deleted the previous transition entities before processing them.
It also summed finite manifold impulses without detecting overflow.

Publication now prepares and validates the entire batch before changing any
published ECS state. Invalid event/contact fields or aggregate impulse overflow
return false and retain the prior tick, pair entities, transition entities and
entity generations. Failed count/read operations also retain that publication.
`LastError` distinguishes ProviderUnavailable, ReadFailed, InvalidContact,
InvalidEvent and ImpulseOverflow. Scene includes this error in its existing
capture diagnostic. Successful publication and Clear reset it to None.

Events validate nonzero distinct IDs, boolean flags and the impossibility of a
removed start. Contacts validate nonzero distinct IDs, boolean sensor, finite
point/normal and finite nonnegative impulse. Zero sensor geometry remains valid;
normal length is not constrained. Neither contacts nor events require current
body membership: destroyed-body lifecycle records retain their historical IDs.
No body identity, native provider, authored schema or managed API changed.

This guards publication, not provider rollback or event replay. If a failed
capture is followed by another solve, transient events from the failed tick can
be replaced by that solve; endpoint reconciliation resumes from the retained
publication. Allocation failure, concurrent mutation and malformed pointer spans
are outside this main-thread provider contract. Scene still solves worlds
separately; authored components and pose ownership remain unfinished. No D3c
callback dispatch was added.

## Verification

Linux x64 Debug/JIT. Raw evidence: [contact-validation/](contact-validation/).

Fault injection overrides only the buffer reads on a null-native Rapier adapter
(the native destructor explicitly accepts null). Tests cover negative count
reads, count/read mismatches in both streams, malformed records after a valid
prefix, every identity/flag field, nonfinite geometry, negative/nonfinite
impulses, aggregate overflow, missing provider, exact retained entity generations,
valid retry continuing Stay, removed historical IDs and Clear after failure.
Existing actual-provider refresh, CCD, Scene lifecycle, assignment and independent
world gates also pass.

| Command from suite root | Result/evidence |
|---|---|
| `git status --short --branch`; `git log -3 --oneline`; `git worktree list --porcelain`; reviewed-pin `git merge-base --is-ancestor` | Clean intended branch/registration/ancestry PASS |
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](contact-validation/engine-build.txt) PASS; regenerated 731 bindings, unchanged ABI `7d53a43cda9c2060`, no generated API diff |
| `./build/Debug_Linux64/TallowLauncher/TallowLauncher --game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host gates](contact-validation/scene-test.txt) PASS, new contact-validation and all prior corresponding gates |
| Same launcher/project `--headless --frames 9000` | [Baseline](contact-validation/baseline-headless.txt) PASS, unchanged D1 y=0.4800/contact/trigger/ray/hierarchy/Start once/Destroy |
| After full binding generation: `BeefBuild -workspace="$PWD/Player" -config=Debug -platform=Linux64 -verbosity=minimal` | [Player build](contact-validation/player-build.txt) PASS |
| Engine SDK `dotnet build Managed/Tallow.Build/Tallow.Build.csproj --no-restore --verbosity quiet` | [Exporter build](contact-validation/exporter-build.txt) PASS; `tools/dotnet_sdk.py` selects SDK |
| Engine SDK exporter, isolated copy of every tracked baseline file, fresh packed Linux Debug/JIT export | [Export](contact-validation/export-packed.txt) PASS; [exact command](contact-validation/export-command.txt), [output](contact-validation/export-output.txt) |
| In export: `./SuiteBaseline3D --headless --physics2d-test`; `./SuiteBaseline3D --headless --frames 9000` | [Packed gates](contact-validation/packed-scene-test.txt) and [baseline](contact-validation/packed-baseline.txt) PASS |
| Prior gate comparison, tracked baseline/source preservation, ancestry, whitespace and roadmap invariants | [Verification](contact-validation/verification.txt) PASS |

No compiler/runtime fixes required. Existing unrelated compiler warnings and
expected refusal diagnostics remain. Native/sanitizer suites not repeated
(native unchanged). Actual Rapier3D gates SKIP (archive not linked). Interactive
editor, new loose export, NativeAOT, authored planar persistence, networking/replay
and non-Linux execution remain unverified. Full supported matrix stays D13a.

## Exact remaining work

Resume [contact-assignments.md](contact-assignments.md#exact-remaining-work) and
[source-changes.md](source-changes.md#exact-remaining-work), without repeating the
verified validation, assignment/reference, facade, geometry/query or live-control
work:

1. Whole-world immutable staging/publication/rollback/crash recovery, cleanup and
   deletion/restoration/external-writer races; actual asset completion, immediate
   preview invalidation/offline reassignment/global orphan handling; revision
   activation/transactional metadata/selected-engine gates/idempotent migrations.
2. Authored ECS Rigidbody2D/Collider2D/Joint2D data/state beside 3D, common lifecycle,
   queries, validation, layers/materials and scene/prefab/project persistence.
   Owned teardown retains full Bind references. Compound/per-collider identity,
   materials/mass and removal-before-first-capture identity history remain.
   Wire live controls/actions and geometry/local angle into synchronization with
   diagnostics/recovery.
3. Persist Transform owner and install guarded capture/prepare/solve/readback/
   follower-refresh/single-commit coordination, parenting/freeze/recovery/late
   edits and follower listener/material/recontact/waking/action policy. Use facade
   SetStepMotion/history invalidation/exact commit acknowledgement; capture
   Contacts2D after final refresh then prune Bodies2D. Rapier3D support or explicit
   mixed-owner rejection remains.
4. Managed component/query APIs/degree conversion, regenerated bindings and full
   authored-feature/both-body teleport/parent/off-plane/owner-transition/follower-
   joint/debug/error host/player conformance and provider CCD limits.

Full binding generation precedes Player compilation. D3b stays unchecked with
identical checklist wording. No other item started. Commit ID is in the roadmap.

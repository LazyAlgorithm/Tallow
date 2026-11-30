# D3b checkpoint: compound planar bodies

Verified portion, 2026-11-29. **D3b remains open.** Resumed the clean registered
worktree at `9160ee4f591f6ecdc3105e7f9099b8262e3539ff` and read the generated
context, `ARCHITECTURE.md`, [automatic body synchronization](automatic-body-sync.md)
and the planar provider/scene sources it names. No other item started.

## Change and boundary

### Provider (Rapier2D)

`TnQueryHit2D` now carries the 0-based collider index within the body, and
`TnContact2D` carries `colliderA`/`colliderB`. The native `Body` record owns an
ordered collider list; index 0 is the creation collider and additional colliders
keep their insertion index for the body's lifetime. New entrypoints:

- `tn_physics2d_add_collider` inserts an extra box/circle/capsule with a body-local
  offset, collider-local angle, sensor state, mass, friction, restitution, filter
  and default Average combine rules. It is all-or-nothing: a rejected insert or
  mass recomputation removes the partial collider. The body's total mass is
  recomputed immediately.
- `tn_physics2d_collider_count` and per-collider live setters
  (`mass`, `friction`, `restitution`, both combine rules, filter, sensor) address
  an existing index. Body-level setters keep addressing collider 0 only, so
  per-collider authoring is never overwritten by a body-level edit.
- Queries, contacts and pair membership treat every collider as part of its body;
  `PairTouching` reports a body pair touching when any collider pair has an active
  contact. Pair events stay body-pair keyed.

The stub build without `TALLOW_RAPIER2D` exports every new symbol. No Rapier struct
crosses the ABI and the engine binding ABI hash is unchanged.

### Authored data and automatic synchronization

A compound body is authored as a `Rigidbody2D` with its own `Collider2D` plus any
number of `Collider2D` components on active descendant objects that have no
`Rigidbody2D`. A nested `Rigidbody2D` ends the descent: that object and its
descendants belong to their own body. Descendants are consumed in deterministic
`GameObject.Id` order. Additional colliders carry their own shape, offset,
collider-local angle (world-scaled through the full ancestor chain), material,
combine rules, filter, sensor state and `Collider2DData.mass`; the body's own
collider keeps the existing `Rigidbody2D.mass` contract.

`PhysicsBodyPreparation2D.PrepareCollider` rebases a descendant's prepared world
shape into the body's local frame without writing any Transform.
`PhysicsBodyPreparation2D.Gather` collects the compound for creation and for the
pre-solve comparison. Any invalid descendant keeps the whole body editable and
uncreated, exactly as invalid body/primary-collider authoring does.

`Scene.OwnedBodies2D` retains the prepared additional colliders with the owned
record and frees them on release/retirement. A pass compares the current compound
with the creation snapshot; adding, removing, enabling/disabling, moving or
re-authoring any descendant replaces the body from current authoring. Body-level
live settings keep their existing in-place path. Invalid authoring still never
blocks the planar solve, and creation/release failures still withhold it for retry.

`Collider2D.SimulationStatus` is now per collider: valid data reports
`Synchronized` only while its nearest ancestor body holds a live owned assignment
that includes it, `SynchronizationPending` otherwise (including a collider with no
ancestor body), and the validation error otherwise. `Rigidbody2D` keeps its
same-entity status. `Scene.OwnedBodies2D.Includes` exposes the collider membership
used by that diagnostic.

### Boundary

The shared freeze/recovery integration is **not** included: D3b4 has not installed
the shared freeze policy, so planar cleanup failures keep the existing
D3b2a/D3b3 behaviour (retain ownership and withhold the planar step/contact capture
for retry). Body action authority remains with the future pose coordinator and
managed APIs remain D3b5. Persistence of the new `Collider2DData.mass` field uses
the existing reflected component serializer; no provider reference is serialized.
Compound pair events remain body-pair keyed, so one collider stopping while another
still touches can still produce the existing Exit-then-Enter history for that tick.

## Verification

Linux x64 Debug/JIT only. Raw evidence: [compound-bodies/](compound-bodies/).

| Command from the worktree root | Result/evidence |
|---|---|
| `./build.sh --config Debug --jobs 8 --skip-shaders` | [Build](compound-bodies/engine-build.txt) PASS; 739 bindings, unchanged ABI `4600cc108391b7e5` |
| Launcher `--game --project "$PWD/tests/fixtures/2d-suite-baseline" --headless --physics2d-test` | [Host conformance](compound-bodies/scene-test.txt) 69 RESULT PASS, 0 FAIL, including new `D3b compound-provider` and `D3b body-compound` gates |
| Same Launcher/project `--headless --frames 9000` | [3D baseline](compound-bodies/baseline-headless.txt) PASS, unchanged y=0.4800 and lifecycle counters |

The recorded runner exits 133 from the pre-existing Debug static-teardown trap after
all PASS output (the unmodified `9160ee4f` binary reproduces it).

The new provider gate covers collider addition and indexing, invalid/foreign
input rejection, per-collider query identity, overlap hits, material/mass/filter/
sensor edits, summed collider masses, contact collider identity, compound
body-pair touching and multi-collider teardown. The new scene gate covers automatic
compound/descendant consumption, per-collider diagnostics, nested-body boundaries,
geometry and membership replacement, dynamic descendant addition/removal,
enable/disable, invalid-authoring retirement without withholding the solve,
automatic recovery and whole-compound removal.

Not verified: interactive editor/Inspector play, managed authoring, packed export,
NativeAOT, replay/networking, non-Linux targets, mixed-reflection compound frames
beyond the shared preparation validity rules, per-collider contact-event
refinement, and the shared freeze/recovery policy. Full supported matrix stays D13a.

## Exact remaining work

Continue with D3b3/D3b4/D3b5. Do not repeat verified explicit/automatic body
creation, live body settings, geometry retirement, compound authoring or per-collider
provider support.

1. Install the shared pose coordinator and freeze/recovery policy (D3b4), then
   route planar cleanup failures through it; D3b2b's conditional integration remains.
2. Automatic joint consumption, live joint/body pose synchronization and joint
   diagnostics (D3b3).
3. Managed 2D APIs/bindings and full both-body conformance (D3b5), then persistence
   of automatic simulation and the full build matrix.
4. If contact history for compounds must not churn on a single collider stop, add
   body-pair collider reference counting to the reconciler (not claimed here).

D3b remains unchecked with identical checklist wording. No other checklist item
started.

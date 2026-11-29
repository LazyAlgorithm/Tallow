# D2 verification record — 2026-11-26

Scope: design/documentation only. Host: Linux x64, suite branch `feature/2d-suite`,
starting HEAD `bbe3a9a0a2599e73d5dd14399f0500d7351ea113`. No runtime, generated
bindings, assets, fixture code or provider selection changed. No build, export
or physics/render run was necessary for this documentation-only item; the D1
platform matrix remains unchanged, with runtime D12 and D13a checks pending.

## Commands and results

All commands ran from `/home/zerker24/GitWorktrees/tallow-2d-suite` unless a `-C`
path is shown. Commands using `rg`/`sed` below are inspection, not runtime tests.

- `cat '/home/zerker24/Desktop/Tallow 2D Suite Progress.md'`: read whole roadmap
  before acting; selected D2 only.
- `rg --files -g AGENTS.md ... /home/zerker24/GitWorktrees`: suite has no local
  AGENTS; read source `/home/zerker24/GitWorktrees/tallow-dev/AGENTS.md` and suite
  `ARCHITECTURE.md`. Checked ancestor AGENTS paths; none present.
- `git status --short --branch`, `git rev-parse HEAD`,
  `git worktree list --porcelain`: clean registered suite on intended branch at
  D1 commit; source worktree still at reviewed pin.
- `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD`:
  exit 0, reviewed baseline is ancestor. Setup unnecessary.
- `sed -n '1,210p' docs/2d-suite/baseline.md`: read D1 gaps, matrices and fixture.
- Targeted `rg -n` and `sed` reads of `Scene.bf` (TickStart/Tick/Replay/Frame),
  `PhysicsWorld.bf` (Step 1060–1123), `Rigidbody.bf` (handle/data/state),
  `Camera.bf` (projection 1–100), `TextureOptions.bf` (1–85),
  `RenderView.bf` (pass/sorting declarations), `SceneSerializer.bf`
  (header/save/unknown component/load paths), `Prefab.bf` (Instantiate) and
  managed `Script.cs` (GameObject and component APIs): anchors agree with the
  baseline. In particular Step currently publishes transforms directly and
  the scene format currently has no version gate; design marks both changes
  as future requirements, not existing capabilities.
- `git -C /home/zerker24/GitWorktrees/tallow-dev status --short --branch`:
  still dirty dev ahead 4; no operation wrote there.
- `git -C /home/zerker24/GitWorktrees/tallow-dev diff --binary --no-ext-diff | sha256sum`:
  `6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`.
  Final repeat matched. Source checkout, other worktrees and compiler left intact.
- `git diff --check`: exit 0 after document creation and final review.
- `git diff -- ARCHITECTURE.md` and staged full diff: reviewed only design note,
  architecture index link and this verification record. No behavior change.

## Exit-criteria review

| D2 requirement | Contract coverage / review result |
|---|---|
| One GameObject/entity; shared and either/both dimensional components | Architecture decision; no proxy objects or dimension mode; same-entity query specified. PASS |
| Reuse C# Component/GameObject, lifecycle, scripts, Transform, serialization, queries | Reuse table and architecture decision, existing API names anchored to Script.cs. PASS |
| Typed dimension-specific state and Inspector | Reuse table and Inspector section, Vector2/angle vs Vector3/quaternion, both component lists visible. PASS |
| Plane, handedness, units, pivots | Coordinates section, +90-degree sign, metres and PPU, trim/pivot rules and collider projection validity. PASS |
| Sorting, camera, pixels, filtering, material/shaders | Camera section, stable layer/order/tie rules, depth/mesh policy, multiple camera composition, pixel formula, render-only snapping, import preservation and explicit shader capabilities. PASS |
| Scene save compatibility and versioning | Migration section, schema 0/1 rules, old-reader limitation, unknown field preservation, stable IDs, scene/prefab/hot reload, transactional saves. PASS |
| World ownership, single writer per channel | Scene lifetime, ownership table, prepare/solve/commit, follower policy, teleport/parent/tilt rules. PASS |
| Flecs world and schedules, cross-dimension rules | Named existing pipelines/phase insertion, two-world integration dependency resolution, replay/callback timing, dimension-local queries/contacts/forces. PASS |
| D12 same entity, both renderers/bodies and one script | Fixture table covers both authority runs, independent rendering/world membership, typed callbacks, persistence, export and D1 regression. PASS (specification only) |
| Short architecture note, migrations and verifiable future gates | Architecture decision at top, main ARCHITECTURE.md link, migration gates and D12 assertions. PASS |

Review refinements: resolved the cyclic dependency from opposite pose owners by
specifying one integration per world with tick-start followers, then refreshing
both follower/contact sets without integrating again. Exposed the resulting
one-tick influence rather than promising coupled dynamics. Schema compatibility
explicitly distinguishes unknown-component preservation already present from
unknown-known-field preservation still required. Pixel snapping never modifies
physics or shared transforms. Auto preserves the priority of existing 3D bodies.

Known design constraints: no automatic cross-world impulses, no two free dynamic
poses for one shared Transform, one-tick follower influence, no transparent mesh
interleaving by sprite sort order, no pixel-perfect arbitrary camera rotation,
no old-engine editable schema-1 guarantee. Provider contact-refresh capability
is an explicit D3 spike gate, not verified here. Platform execution remains D12/
D13a work. These are specified boundaries, not unresolved D2 decisions.

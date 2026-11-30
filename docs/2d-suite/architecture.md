# Dimension-neutral GameObject and ECS contract (D2)

Status: accepted design for the 2D suite, 2026-11-26. This is a specification,
not a claim that the planned APIs or systems exist. Reviewed engine baseline:
`5ff2f02326d7a7eefa2e4d76b2f9fffceb408896`; D1 evidence commit:
`bbe3a9a0a2599e73d5dd14399f0500d7351ea113`. Implementation belongs to D3–D12.

## Architecture decision

One scene owns one Flecs `World`. One `GameObject` maps to exactly one entity;
adding a sprite or a second physics body never creates a proxy GameObject,
second identity, second Transform, or an entity-wide dimension mode. A scene
may own two **physics** worlds; neither is another ECS world. Components select
systems by their types, independently of which other components are present.

Keep the current C# `GameObject(SceneId, Id)`, `IComponent`, built-in component
handles, `Script`, Transform, hierarchy, enabled state, pending Starts,
Awake/Start/Update/FixedUpdate/LateUpdate/Destroy, script attachment, component
lookup, ECS queries, scene/prefab references and serialization paths. Native
class components still use `Component`; do not invent `GameObject2D`,
`Script2D`, `Transform2D`, `Scene2D`, or a second managed lifecycle. Validate
scene/session and entity generation exactly as today. A shared script can call
`GetComponent<SpriteRenderer>()`, `GetComponent<MeshRenderer>()`,
`GetComponent<Rigidbody2D>()` and `GetComponent<Rigidbody>()` on itself.
Queries with both renderer/body types must match that same entity once.

| Reuse unchanged in principle | Distinct typed state/behavior required |
|---|---|
| Identity, activation, Transform, parenting, lifecycle, scripting, input, audio, UI, selection, undo, assets, networking infrastructure | `SpriteRenderer` (sprite/region, tint, material, flip, pivot, size, sorting, snapping) |
| Camera and its existing perspective/orthographic projection | `Rigidbody2D`, `Collider2D` and concrete planar shapes, `Joint2D`, planar physics world/provider and `Physics2D` queries |
| Material/texture assets, import and GPU lifetime infrastructure | Typed 2D contact/trigger records and `OnCollision*2D` / `OnTrigger*2D` callbacks |
| SceneSerializer, Prefab, component registry, managed bindings and ECS query API | `Animator2D` and planar clip/rig state where sprite timing or rig semantics differ; reuse controller/event concepts |

These are proposed public names, not generated APIs at this pin. Keep existing
3D names (`Rigidbody`, `Collider`, `Physics`, `MeshRenderer`) and behavior.
Don't duplicate common enums, asset references or lifecycle APIs just to add a
`2D` suffix. Register persistent data and transient backend state separately on
the same entity, following `RigidbodyData/State` and component handles.

## Coordinates, scale and sprite geometry

- Retain Tallow's left-handed world: +X right, +Y up, +Z forward, clockwise mesh
  fronts, native column vectors and `Projection * View * Model`. The 2D physics
  plane is world XY, not an arbitrary plane per object. Z does not partition
  2D collisions. Use collision filters for separate planar gameplay spaces.
- A default planar camera sits at negative Z, faces +Z and has +Y up. A positive
  planar angle rotates +X toward +Y on screen: `(cos(a), sin(a))`. Public 2D
  rotation is degrees, angular velocity degrees/second; adapters convert to
  backend radians and signs. Unit tests must pin +90 degrees to +Y, rather than
  assuming a native quaternion helper has this sign.
- One world unit is one metre; seconds, kilograms, m/s and m/s² remain shared.
  Default planar gravity is `(0, -9.81)` m/s². Texture resolution never rescales
  physics. Default sprite pixels-per-unit (PPU) is 100, positive and finite.
  A 100×50 source region therefore has natural size 1×0.5 world units at scale 1.
- Sprite vertices live in local XY at local Z=0, transformed by the full shared
  Transform. A tilted sprite can appear in a perspective camera without gaining
  a volumetric collider. Flip changes UVs only; it changes neither pivot, pose,
  collider nor scale. Bounds use transformed corners and conservative thickness
  for culling, not a fake mesh component.
- Pivot is normalized in the untrimmed region, origin bottom-left, +Y up; default
  `(0.5,0.5)`, with values outside [0,1] allowed. Local vertex coordinate is
  `(pixel - pivot * untrimmedSize) / PPU`, then explicit size and Transform scale.
  Trim offsets preserve the untrimmed origin; image top-left/UV conventions are
  converted once at import. Pivots use source pixel edges, not texel centers.
- Planar physics uses world XY and planar angle, ignoring visual Z and residual
  tilt. Collider dimensions use positive absolute world XY scale; negative scale
  mirrors polygon geometry with winding repaired. Tilted/sheared hierarchies or
  zero scale cannot silently change collision shape: diagnose and disable that
  planar collider until valid. Off-plane rotation is still legal for rendering.

## Camera, sorting, pixels and materials

Reuse `Camera`/`CameraSettings`. `orthographicSize` remains half-height in world
units; perspective FOV/near/far remain unchanged. Cameras may see either or both
renderer types through ordinary object-layer culling plus a typed render mask
(`Meshes`, `Sprites`, or both; legacy default both). This mask controls rendering
only. It must not hide the other component in the Inspector or queries.

Sprite sorting layers are project assets with stable IDs and an ordered list,
not GameObject collision/culling layers. Default is stable layer `Default`,
order 0; order is signed int32. Missing layer IDs diagnose and use Default for
rendering while preserving the saved ID. In the sprite pass draw ascending
layer rank, ascending order, decreasing camera-space depth (far to near), then
persistent scene object ID and renderer slot. Later draws cover earlier ones.
Batch only adjacent compatible draws; never reorder transparency for textures.
Runtime clones receive stable per-instance scene IDs for the final tie-break.

Per camera: existing opaque/cutout meshes write depth; world sprites render in
a dedicated ordered pass after existing mesh transparency and before viewmodel
and post effects. Sprite depth test against opaque depth is on, depth writes
are off. Sprite sorting does not reorder meshes. Transparent mesh/sprite
interleaving is deliberately pass-based: sprites blend over transparent meshes
unless occluded by opaque depth. An explicit sprite overlay material disables
depth testing. No implicit Z offset or mesh sorting-field migration. Reserve
and document a bgfx view within each camera's 25-view range at D4; preserve
existing view dependencies and fallback rendering. Multiple cameras have
explicit priority (then persistent camera ID), viewport, color/depth clear
policy and target; render each to completion. Overlay cameras retain color and
can clear depth. No global sprite pass spanning unrelated camera targets.

Camera pixel settings extend the same Camera: pixel-perfect off by default,
reference PPU 100 and reference resolution 320×180. In pixel-perfect mode use
an axis-aligned orthographic camera; render a reference-resolution target with
half-height `referenceHeight / (2 * referencePPU)`, upscale by integer
`floor(min(viewportWidth/referenceWidth, viewportHeight/referenceHeight))`,
center and letterbox. If scale <1, retain the reference target and downsample
with a diagnostic that pixel-perfect presentation cannot be met. Arbitrary
camera rotation/perspective keeps normal rendering and diagnoses incompatible
pixel-perfect settings. Never silently change a perspective camera to ortho.

Sprite snap setting is `Inherit`, `Off`, or `On` (default Inherit, follows
camera pixel-perfect). After interpolation, quantize the camera-relative pivot
in camera X/Y to the reference target's pixel-edge grid; use
`floor(value * referencePPU + 0.5) / referencePPU` (ties toward +infinity).
Apply the resulting delta to render vertices only. Camera render translation
is quantized to that same world grid first. Preserve Z, quaternion, scale,
physics poses and authoritative Transform; snap never writes back into ECS.
An odd-sized centered sprite can retain half-pixel edges: the pivot grid is
explicit, not an automatic pivot rewrite. Pixel-perfect fixtures should use
pixel-edge aligned pivots. Snap On without a compatible pixel camera diagnoses
and uses unsnapped geometry. PPU on an asset and camera reference PPU are distinct:
only equal values at scale 1 give one source pixel per reference pixel.

Keep texture `.import` defaults and `TextureOptions` semantics for existing
assets. New sprite imports may offer a pixel-art preset: Nearest, Clamp,
mipmaps off, compression off, full resolution on; selecting it is explicit.
Default remains the existing anisotropic/linear filtering and mip behavior.
A renderer sampler override uses draw-local flags, never mutates the shared
texture used by a MeshRenderer. Atlas padding/extrusion and mip-safe regions
must prevent bleeding; source sprite IDs survive repacking (D9).

Use existing material asset identity, shader compilation, resource retirement,
pack-aware reads and backend fallback. Sprite default is unlit straight-alpha,
SrcAlpha/OneMinusSrcAlpha RGB, One/OneMinusSrcAlpha alpha; decode color textures
as sRGB and blend in linear space. Tint multiplies texture and material tint.
Opaque/cutout sprite alpha modes remain in the sprite pass and use the same
sorting/depth policy; cutout uses a serialized threshold. Shaders declare
sprite vertex/UV support; incompatible mesh shaders diagnose and use an error
sprite material, never silently reinterpret mesh vertex layouts. Optional lit
sprites arrive in D8, with normal textures linear and explicit tangent/channel
convention. Unlit does not depend on a light or normal map. Sprite shadows and
3D lighting interaction require explicit capabilities; default off. Never
change a shared mesh material or importer when attaching a SpriteRenderer.

## Physics lifetime and a single pose writer

Scene owns existing `PhysicsWorld` (3D) and optional `PhysicsWorld2D`, both
feeding the scene's one ECS world. Reuse provider registry/project selection,
but introduce a genuinely planar backend interface (Vector2, scalar angle,
2D shapes/queries), not Vector3-shaped 3D calls with Z zeroed. Body handles are
world/dimension-scoped and transient. Instantiate selected worlds on play/load,
register bodies after pending Starts, and dispose contacts, joints and bodies
before their world on stop/unload. Disable/destroy affects only attached
components; stale handles never cross scenes. Additive objects use the owning
runtime Scene's worlds, matching existing additive ownership. Provider changes
require an explicit stop/rebuild; unsupported providers leave typed components
saved and inspectable, with an availability diagnostic and no silent fallback.

Expose shared `Transform.physicsPoseOwner`: `Auto` (default), `Transform`,
`Physics2D`, `Physics3D`. It is a pose policy, not an object dimension. Auto
resolves enabled registered components: Rigidbody wins if present, otherwise
Rigidbody2D, otherwise Transform. Resolve once at tick start and display the
resolved owner; backend failure cannot transfer authority silently. Explicit
unavailable owner freezes physics writes with a diagnostic. This new setting
uses shared Transform storage/serialization, not another component hierarchy.

| Resolved owner | XY translation | Z translation | Planar twist | Residual tilt | Scale |
|---|---|---|---|---|---|
| Transform | authoring/gameplay | authoring/gameplay | authoring/gameplay | authoring/gameplay | authoring/gameplay |
| Physics2D | 2D solver | input snapshot | 2D solver | input snapshot | input snapshot |
| Physics3D | 3D solver | 3D solver | 3D solver | 3D solver | input snapshot |

There is one **commit system**, `PhysicsPoseCommit`, writing the shared pose
once from these selected sources, never two `SetPositionAndRotation` calls
racing by schedule order. Scripts, networking, navigation and animation submit
pose changes before capture; their existing Transform setters remain the
public surface. Changes after capture (including contact callbacks) are queued
for the next fixed tick. Render interpolation is a separate read-only pose.
Existing 3D-only behavior, including pre-step Transform edits winning, must be
preserved. The pinned `PhysicsWorld.Step` currently both steps and writes;
D3b must split prepare/solve/readback/commit for mixed ownership, not merely
append another world.Step after it.

If both bodies exist, the owner body simulates its configured body type; the
other is an **effective kinematic follower** for its entire pose, regardless
of its saved Dynamic selection. Show saved and effective type and the reason
in both Inspectors. With Transform ownership both follow. Do not attempt two
independent dynamic solutions for overlapping channels, split XYZ between
solvers, or let a follower overwrite the owner. Forces/velocity writes to a
follower return a typed non-authoritative error (and managed diagnostic), not
silent success. Changing ownership is explicit and applies next tick, resets
interpolation, synchronizes both poses, and zeroes follower-derived velocities
before the new owner takes over. Joints touching followers obey that world's
normal kinematic limitations and report unsupported constraints.

To preserve off-plane pose with Physics2D ownership: represent world rotation
as `qResidual * qZ(angle)` with normalized quaternions. On capture obtain twist
by normalizing quaternion `(0,0,q.z,q.w)`, choose the angle nearest the prior
angle (unwrapped), then `qResidual = q * inverse(qZ(angle))`. If the twist norm
is <1e-6, retain the prior angle (zero on first capture) and derive residual
from it. Construct `qZ` using the pinned +X-to-+Y convention. Readback replaces
only XY and angle, preserving captured Z/residual/scale. Never zero Z, rebuild
rotation from Euler XYZ, or flatten a parent transform.

Teleports through existing Transform setters synchronize both backend poses
at next prepare, reset interpolation and retain velocity unless explicitly
set by the body state API. Followers receive zero artificial teleport velocity;
ordinary follow motion uses kinematic targets/derived velocity. Parenting and
reparenting use existing preserve-world options, capture resulting world pose,
commit once in world space, then convert through the current parent inverse.
A noninvertible parent disables simulation with a diagnostic. An ancestor
moving after capture is queued as an external pose change next tick; backend
readback must not apply the parent delta twice. Disabled/removed owner causes
Auto to resolve again next tick; explicit ownership never silently falls back.

## Flecs schedules and interaction rules

Register typed 2D component data/state in `Engine/src/Ecs/World.bf` and the same
component/handle registries as 3D. Queries use required typed IDs, enabled state
and scene ownership; neither a 2D tag nor absence of a 3D component is required.
Main-thread structural changes remain deferred across iteration; workers only
access their chunk columns. Proposed phase names below are implementation
requirements inside existing Scene pipelines, not new loops or nested pipelines.

| Existing location | Required integration |
|---|---|
| `TickStart` / `Tick.Starts` (`OnLoad`) | Pending Starts once, sync both body types, resolve owner and membership; retain CharacterController sync. Network receive stays between TickStart and Tick. |
| `Tick.NativeSystems`, `Tick.Update`, `Tick.FixedUpdate`, navigation and saved transforms | Reuse existing input, fixed delta and script dispatch once. Apply queued external pose commands before capture. |
| `Tick.Physics` (`OnValidate`) | Water as today; capture input; prepare both worlds; integrate each world once against tick-start followers; merge candidate authoritative pose without publishing; refresh follower targets/contacts in both worlds without integrating again; single PhysicsPoseCommit; queue contact records. |
| End of `Tick.Physics`, before `Tick.NetworkSend` | Dispatch 3D contacts first, then 2D, each using existing enter/stay/exit semantics and destruction checks. All callbacks observe the committed pose. No callback during solver execution. |
| `Replay.Physics` before `Replay.Record` | Same owner resolution/prepare/solve/commit order; suppress both dimensions' gameplay contact callbacks. Add 2D state to snapshot/restore only if provider capabilities support it; otherwise reject predicted/lockstep 2D enrollment explicitly. |
| Frame Starts, animation, LateUpdate, skinning | Sync typed component lifecycle once. Animator2D updates in Frame.Animators with shared delta/event routing. Render extraction follows animation/skinning and uses interpolation, sprite culling/sorting/batching per camera. Destruction uses existing Frame.Destroy. |

Entities can choose opposing owners, so one world solve cannot depend cyclically
on the other's readback. Each world therefore has two fixed subphases: solve
its authoritative dynamic bodies against follower kinematics at **tick-start**
poses; then update followers to merged targets and refresh contacts/queries
without a second dynamics integration. This defines one-tick follower influence
on dynamic collision response; never integrate a world twice or promise a
coupled solver. Provider interface must support contact/query refresh (or an
equivalent zero-integration update); D3 must verify this capability. Both worlds
advance exactly the same fixed dt once, including when a world has no owners.
Merge refreshed overlap state with swept/CCD events from the integrated step
before enter/stay/exit diffing; do not lose transient swept contacts or dispatch
duplicate pair events from the refresh.

Contacts, triggers, joints, raycasts, overlap/shape casts, materials, gravity,
sleep and collision layers/masks are dimension-local. `Physics` never returns
a Collider2D; `Physics2D` never returns a Collider. A layer bit may share project
names but cannot create cross-world contact. Bodies sharing the same entity
never collide with each other across dimensions. 2D overlaps ignore Z; a 3D
body does not provide a planar collider implicitly. No automatic impulse,
force, constraint or trigger bridge. A script may explicitly translate a typed
2D event into a 3D command (and vice versa), subject to ownership and next-tick
command timing. Audio/UI/input and entity references remain shared.

## Inspector, persistence and migration

Inspector lists all attached components simultaneously: `Sprite Renderer`,
`Mesh Renderer`, `Rigidbody 2D`, `Rigidbody`, `Box Collider 2D`, `Box Collider`,
etc. Planar fields use Vector2, degrees and 2D shape controls; 3D fields keep
Vector3/quaternions and existing names. Show units, resolved pose owner,
follower status, availability and validation errors on the relevant components.
Add/remove, enabled state, undo and prefab overrides use existing commands.
Use shared Transform controls, with an optional XY tool view; no object-wide
2D/3D switch, hidden component conversion or duplicated script attachment.

1. Retain `.tscene`, SceneSerializer, Prefab and object IDs/reference remapping.
   Existing unversioned files are schema 0. Legacy scenes default Auto ownership,
   no pixel snapping, existing camera projection and import settings; no
   Rigidbody2D or SpriteRenderer is synthesized. D1 fixture must keep behavior.
2. Before persisting new shared Transform/camera fields, introduce a shared
   scene/prefab schema header `format <major> <minor>`; initial extension is
   `format 1 0`. Define the same gate for prefab load/instantiate. Missing header
   reads schema 0. A new reader reads 0 and 1 and, for persisted physics pose
   ownership, 2; writes 0 for untouched legacy content, upgrades on explicit
   save requiring new fields, and writes `format 2 0` for a document carrying a
   `poseowner` line so a revision-1 engine refuses rather than drops it. Keep
   original files until atomic save succeeds. No automatic bulk conversion on
   project open.
3. Unknown major versions must refuse editable loading/saving and explain the
   required engine version. Unknown additive minor fields/blocks must be kept
   verbatim and warned about, or editing must be read-only if preservation is
   impossible. Current unknown **component blocks** are preserved, but arbitrary
   known-component fields/header tokens are not guaranteed; implement this
   preservation before claiming forward-compatible editing.
4. New component blocks use stable fully qualified type names and stable field
   IDs, with per-component `schemaVersion` for migrations. New minor fields have
   explicit defaults. Renames use aliases/`FormerlyNamed` and stable script
   `SerializedFieldId`; never reinterpret existing type IDs or unmanaged ECS
   offsets. Migrations are ordered, idempotent and shared by scene, prefab and
   hot-reload paths; fail transactionally on malformed/unsupported data.
5. Do not claim old engines can safely edit schema 1: the pinned parser ignores
   unfamiliar header lines and may lose new shared fields. Set a minimum engine
   revision in project/export metadata, gate with the upgraded launcher/tool,
   and document old readers as unsupported for writes. Preserve backups and
   offer legacy export only when no new semantics would be lost.
6. Serialize body configuration, owner policy, sprite stable IDs, sorting IDs,
   camera pixel settings and explicit overrides; never backend handles, contact
   caches or interpolated/snapped poses. Defaults must initialize before fields
   and Awake. Missing providers/types retain serialized blocks and diagnostics.
   All new asset reads work loose and packed. Bindings update through
   CSharpBindingManifest, generator and native/managed version check together;
   include JIT, AOT and player registry paths.

Migration gates for implementing items: schema-0 baseline read/save/reopen and
unchanged runtime; schema-1 mixed scene/prefab reference round-trip; missing
provider and unknown component preservation; known-component unknown field
preservation/read-only refusal; future-major rejection; interrupted save leaves
original intact; generated managed/native versions reject mismatch. D2 defines
these gates; it does not report them as executed runtime tests.

## D12 same-entity acceptance fixture

Clone, never replace, `tests/fixtures/2d-suite-baseline` into the D12 sample.
Use one persistent object `MixedActor` with exactly one Transform/entity and
one instance of a shared C# `MixedProbe : Script`, plus SpriteRenderer,
MeshRenderer, Rigidbody2D + BoxCollider2D and Rigidbody + BoxCollider. Use an
asymmetric 100×50 sprite (PPU 100, bottom-left pivot), visible cube, distinct
2D-only and 3D-only floors/triggers, and peers that move independently in each
world. No proxy child for the actor. Use fixed dt 1/60, initial position (0,3,2),
scale 1 and planar angle 0. Additional tilted-parent/off-plane variants are
separate runs of this same fixture. Log entity IDs, tick, owner, component
handles, lifecycle counters, body poses, contact dimensions and query results.

| Run/check | Required observable assertion |
|---|---|
| Composition/API | Both renderer/body lookups and an ECS query requiring all four components yield the actor's one entity. One script receives Awake/Start once per play, one FixedUpdate per tick, and Destroy once. |
| Auto/3D owner | 3D body falls/settles on 3D floor; planar body is marked effective kinematic and follows XY/twist. A 2D peer contacts it; its 2D trigger callback reaches MixedProbe. Planar impulses cannot deflect shared 3D-owned pose. |
| Explicit Physics2D owner | 2D body falls/settles on 2D floor; 3D body is marked kinematic and follows committed full pose. A 3D peer contacts it; 3D trigger callback reaches the same script. Z=2 and captured residual tilt are preserved within 1e-5. |
| Ownership and pose edits | Switch owner at a fixed boundary; teleport to (4,5,7), retain velocities per rule, reset interpolation. Parent/unparent with preserve-world, move parent, repeat with residual tilt. Exactly one pose commit per tick; no double parent delta, jitter or Z flattening. Tilted/sheared planar-collider parent and singular parent diagnose per validity rules; restoring a valid parent recovers. |
| Typed isolation | MixedProbe implements OnCollisionEnter2D and OnCollisionEnter and both trigger families; each sees only its typed peer. Queries in each world return only that world's colliders. A 2D-only and 3D-only collider at equal XY never contact. Change 2D gravity/filter without changing 3D trajectories; repeat reversed. |
| Rendering | Capture orthographic sprite-only, perspective mesh-only, and both-mask camera targets, plus explicit overlay composition. Disabling one renderer leaves the other visible on the same entity. Verify opaque occlusion, sprite/transparent-mesh pass policy, overlapping sprite layer/order/ID ties and incompatible shader diagnostic. |
| Pixels/import | At 320×180 and 640×360 verify 100×50 reference-pixel sprite coverage at integer presentation scales 1 and 2, pivot, flips and nearest filtering. Pan subpixel, confirm snap changes render data only; test default smooth texture on mesh sharing the source and perspective snap diagnostic. |
| Persistence/lifetime | Undo component edits, scene save/reopen, prefab instantiate/reload, play/stop twice, unload/reload, disable body and destroy actor in contact callback. Preserve IDs/references/config; no duplicate scripts/events, leaked body/world or stale query handles. |
| Delivery/regression | Run in editor and packed/loose exported player, compare logs and captures; rerun unchanged D1 3D fixture. Record platform/backend/revision and per-check result, following D1/D13a matrix. Network state/replay only when capabilities are supported, otherwise explicit unsupported result. |

Numerical physics checks use settled height tolerance ±0.05 m (shape dependent)
and pose-follow error <=1e-4 m/radian at commit; angle preservation checks use
normalized quaternion equivalence. Pixel checks compare integer target bounds
and captures, not headless success. Every row needs evidence at D12; unavailable
platforms are pending under D13a, never inferred passes. This fixture tests
independent rendering and world membership with explicit shared-pose authority;
two different free dynamic poses on one Transform are intentionally impossible.

## Source anchors and implementation boundary

- `Engine/src/Scene/{GameObject,Transform,Component,DataComponents,Scene}.bf` and
  `Engine/src/Ecs/{World,Query}.bf`: identity, lifecycle and named pipelines.
- `Managed/Tallow.API/{Script,EcsData,EcsSystems}.cs`: managed handles and queries.
- `Engine/src/Physics/{PhysicsBackend,PhysicsWorld,Rigidbody,Colliders}.bf`:
  selector, current single-world ownership and Step's direct Transform write.
- `Engine/src/Render/{Camera,RenderView,TextureOptions,Material}.bf`: ortho
  half-height, camera views, existing passes, importer/sampler and material rules.
- `Engine/src/Scene/{SceneSerializer,Prefab}.bf`: line-based format, reflected
  fields, saved references and unknown component retention.

D3 must validate planar provider and zero-integration contact refresh; D3a owns
world lifetime; D3b/c own authority/contacts/bindings; D4 owns sprite/pixel passes;
D5 owns Inspector and persistence integration; D12 executes the fixture. No
provider was selected and no runtime implementation was started by D2.

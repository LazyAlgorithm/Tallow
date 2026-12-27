using System;
using System.Collections;

namespace Tallow;

/// Planar backend boundary: metres, seconds, XY, positive radians from +X to +Y.
/// Handles belong to exactly one world and are invalid after destruction/scene stop.
/// No Transform writes or managed callbacks here; ECS authoring is added by D3b/c.
[CRepr]
struct PhysicsPose2D
{
	public Vector2 position;
	public float angle;
}

/// Shared material operation and priority: Maximum > Multiply > Minimum > Average.
/// The higher-priority rule of the contacting pair combines their coefficients.
[Reflect(.All)]
enum PhysicsMaterialCombine : int32 { Average, Minimum, Multiply, Maximum }

/// Polygon is the convex hull of its points; EdgeChain is an open strip through
/// consecutive points (two-sided, no area). Both take PhysicsBodyDesc2D.points.
[Reflect(.All)]
enum PhysicsShape2D : int32 { Box, Circle, Capsule, Polygon, EdgeChain }

/// Polygon/edge-chain points in collider-local metres, relative to the collider
/// centre. The inline capacity keeps prepared bodies plain values the
/// synchronizer copies and compares; authored lists longer than this are invalid.
struct PhysicsPoints2D
{
	public const int32 Capacity = 64;
	public int32 count;
	public Vector2[Capacity] points;

	/// Same count and every point within the relative tolerance.
	public bool Near(PhysicsPoints2D other, float tolerance)
	{
		if (count != other.count) return false;
		for (int i < count)
		{
			let a = points[i];
			let b = other.points[i];
			let scale = Math.Max(1.0f, Math.Max(Math.Max(Math.Abs(a.x), Math.Abs(a.y)), Math.Max(Math.Abs(b.x), Math.Abs(b.y))));
			if (!(Math.Abs(a.x - b.x) <= tolerance * scale) || !(Math.Abs(a.y - b.y) <= tolerance * scale)) return false;
		}
		return true;
	}
}

[CRepr]
struct PhysicsBodyDesc2D
{
	public PhysicsPose2D pose;
	/// Box half size; capsule uses Y for half the straight section (radius is additional).
	public Vector2 halfExtents = .(0.5f, 0.5f);
	public float radius = 0.5f;
	public PhysicsMotion motion = .Static;
	public PhysicsShape2D shape = .Box;
	public int32 sensor;
	/// Polygon/EdgeChain geometry only; primitives ignore it.
	public PhysicsPoints2D points = default;
}

/// Provider settings in metres/kilograms/seconds. Contact filtering is dimension-local.
[CRepr]
struct PhysicsBodySettings2D
{
	public float mass = 1, gravityScale = 1, linearDamping, angularDamping, friction = 0.5f, restitution;
	public uint32 membership = 1, mask = uint32.MaxValue;
	public int32 allowSleep = 1, continuous, freezeRotation;
}

[CRepr]
struct PhysicsVelocity2D
{
	public Vector2 linear;
	public float angular;
}

[CRepr]
struct PhysicsQueryHit2D
{
	public uint32 body;
	public float distance;
	public Vector2 point, normal;
	/// 0-based index of the hit collider within the body; 0 is the creation collider.
	public uint32 collider;
}

[CRepr]
struct PhysicsContact2D
{
	public uint32 bodyA, bodyB;
	public Vector2 point, normal;
	public float impulse;
	public int32 sensor;
	/// Contacting collider indices within bodyA/bodyB.
	public uint32 colliderA, colliderB;
}

/// Per-collider settings for an additional collider. Mass is this collider's
/// share of the body's total; the body's own collider keeps the body-level mass.
[CRepr]
struct PhysicsColliderSettings2D
{
	public float mass = 1, friction = 0.5f, restitution;
	public uint32 membership = 1, mask = uint32.MaxValue;
}

/// One nonsensor contact peer of a body in the current narrow phase.
[CRepr]
struct PhysicsContactPeer2D
{
	public uint32 body;
}

/// Ordered transitions for the last solve plus its follower refreshes. No Stay
/// synthesis or gameplay dispatch here. A swept pair can start and stop in one
/// tick without appearing in Contacts. IDs remain meaningful after removal.
[CRepr]
struct PhysicsPairEvent2D
{
	public uint32 bodyA, bodyB;
	public int32 started, sensor, removed;
}

[CRepr]
struct PhysicsDebugLine2D
{
	public Vector2 a, b;
}

/// Internal provider errors; public component diagnostics are added with authoring.
enum PhysicsJointError2D : int32 { None, InvalidJoint, UnsupportedKind, InvalidSettings, ProviderFailure, ProviderUnavailable }

/// Hinge uses radians/radians per second; slider uses metres/metres per second.
/// Force-based stiffness/damping, capped force (N) or torque (Nm). All floats
/// must be finite, coefficients nonnegative and minimum <= maximum, even disabled.
[CRepr]
struct PhysicsJointControls2D
{
	public int32 limitEnabled, motorEnabled;
	public float minimum, maximum, targetPosition, targetVelocity, stiffness, damping, maxForce;
}

[Reflect(.All)]
enum PhysicsJointKind2D : int32 { Fixed, Hinge, Slider, Rope, Spring }

/// Only the planar world can be made by a planar provider. The inherited 3D factory is unavailable.
abstract class PhysicsBackend2D : PhysicsBackend
{
	public override PhysicsDimension Dimension => .Two;
	public override ModuleKind Kind => .Physics2D;
	// 3D component capabilities never describe planar support.
	public override PhysicsFeatures Features => .None;
	public override PhysicsBackendWorld CreateWorld(PhysicsWorldSettings settings) => null;
	public abstract PhysicsWorld2D CreateWorld2D();
}

abstract class PhysicsWorld2D
{
	public abstract PhysicsBackend2D BackendProvider { get; }
	/// Zero is invalid. IDs are not reused during the world's lifetime.
	public abstract uint32 CreateBody(PhysicsBodyDesc2D desc);
	public uint32 CreateConfiguredBody(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings) =>
		CreateConfiguredBody(desc,center,settings,0);
	/// Collider-local radians; center remains in body-local axes. Body pose and
	/// joint anchors keep the shared Transform frame even for reflected parents.
	public abstract uint32 CreateConfiguredBody(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings, float localAngle);
	/// Add an additional collider to a live body using the creation conventions.
	/// Returns its 0-based index (>= 1), or -1 for invalid input/handle/provider
	/// failure without mutation. Combine rules default to Average and are set
	/// through the per-collider setters. Main thread between solves only; the body
	/// keeps collider 0 as its creation collider, which body-level setters address.
	public abstract int32 AddCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center,
		PhysicsColliderSettings2D settings, float localAngle);
	/// Polygon (convex hull) and edge-chain counterparts of the two creation calls,
	/// taking desc.points with the same centre/angle/settings conventions. A
	/// polygon needs at least 3 non-collinear points, a chain at least 2. An edge
	/// chain has no area, so on a dynamic body it contributes the configured mass
	/// without rotational inertia from its own shape. Zero/-1 on failure.
	public abstract uint32 CreateConfiguredPolygonBody(PhysicsBodyDesc2D desc, Vector2 center,
		PhysicsBodySettings2D settings, float localAngle);
	/// A body with no collider of its own (only `desc.pose` and `desc.motion` apply): it
	/// moves and takes joints and forces, carries `settings.mass`, and nothing touches
	/// it. Added colliders start at index 1. Zero on failure.
	public abstract uint32 CreateEmptyBody(PhysicsBodyDesc2D desc, PhysicsBodySettings2D settings);
	public abstract int32 AddPolygonCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center,
		PhysicsColliderSettings2D settings, float localAngle);
	/// Collider count (>= 1), or -1 for an invalid/stale/foreign body.
	public abstract int32 ColliderCount(uint32 body);
	public abstract bool SetColliderMass(uint32 body, uint32 collider, float mass);
	public abstract bool SetColliderFriction(uint32 body, uint32 collider, float coefficient);
	public abstract bool SetColliderRestitution(uint32 body, uint32 collider, float coefficient);
	public abstract bool SetColliderFrictionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule);
	public abstract bool SetColliderRestitutionCombine(uint32 body, uint32 collider, PhysicsMaterialCombine rule);
	public abstract bool SetColliderFilter(uint32 body, uint32 collider, uint32 membership, uint32 mask);
	public abstract bool SetColliderSensor(uint32 body, uint32 collider, bool enabled);
	/// Replace physical membership/mask without recreating bodies/joints. Queries
	/// select membership independently of mask; zero/high bits are valid. Contacts
	/// publish on the next solve/refresh. Edits retain existing ordered events;
	/// a solve replaces the event buffer, whereas refresh appends to it.
	/// Same-value calls preserve sleep. Main thread between solves only.
	public abstract bool SetCollisionFilter(uint32 body, uint32 membership, uint32 mask);
	/// Live solid/trigger switch retaining identity, motion, settings, queued forces/
	/// targets, joints and existing events. No-op preserves sleep. Query sensor
	/// filtering changes immediately; contacts change at the next solve/refresh.
	/// Main thread between solves; false for invalid handle/provider failure.
	public abstract bool SetSensor(uint32 body, bool enabled);
	/// Live coefficients, matching creation: finite friction >=0, restitution in
	/// [0,1]. Independent edits retain the other coefficient and configured combine
	/// rules, bodies/joints/state and events. Next solve wakes existing contact peers
	/// and updates combined coefficients. No-op preserves sleep.
	/// Main thread between solves. False for invalid values/handles/provider failure.
	public abstract bool SetFriction(uint32 body, float coefficient);
	public abstract bool SetRestitution(uint32 body, float coefficient);
	/// Independent live rules; creation defaults to Average. Retain coefficients,
	/// bodies/joints, motion, pending forces/targets and events. No-op preserves sleep;
	/// changes update cached contacts and wake peers on the next solve.
	/// Main thread between solves; false for invalid rule/handle/provider failure.
	public abstract bool SetFrictionCombine(uint32 body, PhysicsMaterialCombine rule);
	public abstract bool SetRestitutionCombine(uint32 body, PhysicsMaterialCombine rule);
	/// Finite signed multiplier of world gravity, matching creation. Zero disables
	/// gravity; negative reverses it. Changes wake dynamic bodies; equal values
	/// preserve sleep. Retains bodies/joints, pose, velocity, force/target and events.
	/// Static/kinematic bodies retain the setting for a later dynamic transition.
	/// Main thread between solves; false for invalid value/handle/provider failure.
	public abstract bool SetGravityScale(uint32 body, float scale);
	/// Independent finite nonnegative damping coefficients, matching creation.
	/// Changes wake dynamic bodies; equal values preserve sleep. Retains the other
	/// coefficient, bodies/joints, pose, velocity, force/target, CCD and events.
	/// Static/kinematic bodies store values for later dynamic transitions.
	/// Main thread between solves; false for invalid value/handle/provider failure.
	public abstract bool SetLinearDamping(uint32 body, float coefficient);
	public abstract bool SetAngularDamping(uint32 body, float coefficient);
	/// Live full (bullet) CCD. Changes wake dynamics; equal values preserve sleep.
	/// Retains identity, pose, motion, force/target, joints and events. Stored on
	/// static/kinematic bodies for later dynamic transitions. Main thread between
	/// solves; false for invalid handle/provider failure. This pin automatically
	/// sweeps fast dynamics against fixed colliders even when false. Full CCD adds
	/// moving bodies, except bullet-vs-bullet. Sensors sweep without blocking.
	public abstract bool SetContinuous(uint32 body, bool enabled);
	/// Live angular lock, matching creation. Changes wake dynamics; no-op preserves
	/// sleep. Enabling clears dynamic spin; locked dynamics ignore angular velocity
	/// assignments and torque. Unlocking does not restore spin. Retains pose, linear
	/// velocity, forces/targets, identity and events. Kinematic targets and teleports
	/// still set angle. Stored through motion transitions. Main thread between
	/// solves; false for invalid handle/provider failure.
	public abstract bool SetFreezeRotation(uint32 body, bool enabled);
	/// Finite positive kilograms for the body's creation collider (index 0).
	/// Immediately recomputes total mass/inertia, so a compound body's impulses use
	/// the recomputed total. Changes wake dynamics; no-op preserves sleep. Preserves
	/// velocity (not momentum), pose, queued forces/targets, joints, settings,
	/// identity and events. Stored through static/kinematic transitions. Main thread
	/// between solves; false on invalid input/handle/provider failure. Address a
	/// later collider's mass with SetColliderMass.
	public abstract bool SetMass(uint32 body, float mass);
	/// Live sleep policy, stored through static/kinematic transitions. Disabling
	/// wakes dynamics; enabling preserves motion/sleep and uses default thresholds.
	/// Equal values preserve the sleep timer. Retains pose, queued forces/targets,
	/// joints, settings, identity and events. Explicit SleepOperation(0) fails while
	/// disabled. Main thread between solves; false on invalid handle/provider failure.
	public abstract bool SetAllowSleep(uint32 body, bool enabled);
	/// Effective motion transition retains handles, shape, settings and joints;
	/// clears velocity, forces, torque and pending target. Same-type is a no-op.
	/// The coordinator must invalidate interpolation/rollback history separately.
	public abstract bool SetMotion(uint32 body, PhysicsMotion motion);
	/// -1 invalid; bits: sleeping=1, CCD=2, dynamic=4, kinematic=8, static=16.
	public abstract int32 BodyStatus(uint32 body);
	public abstract bool GetVelocity(uint32 body, out PhysicsVelocity2D velocity);
	/// Locked dynamics accept linear velocity and clamp requested angular velocity to zero.
	public abstract bool SetVelocity(uint32 body, PhysicsVelocity2D velocity);
	/// Force/torque last one tick; impulse changes momentum immediately. Rejects nondynamic bodies.
	public abstract bool Push(uint32 body, int32 operation, Vector2 value);
	/// World-space vector/point, operation 0 force (N), 1 impulse (Ns). Uses
	/// current center of mass, including collider offset/rotation. Force and its
	/// torque last one fixed tick; impulse changes velocity immediately. Wakes
	/// dynamics and honors rotation locks. Rejects nondynamic/invalid bodies,
	/// operations, nonfinite inputs and overflowing lever-arm arithmetic. Retains
	/// settings, identity, joints and events. Main thread between solves only.
	public abstract bool PushAtPoint(uint32 body, int32 operation, Vector2 value, Vector2 worldPoint);
	public abstract bool SleepOperation(uint32 body, int32 operation);
	public abstract bool SetKinematicTarget(uint32 body, PhysicsPose2D pose);
	public abstract bool RaycastHit(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, out PhysicsQueryHit2D hit);
	/// All intersected colliders sorted by distance, then body ID. Returns total
	/// count even when the buffer only fits the nearest prefix. Empty span counts
	/// hits. Solid interior origins hit at zero. Unit direction, finite positive
	/// distance/endpoint and zero or world-local live exclusion required. Mask
	/// selects membership independently of physical pair masks. Invalid input or
	/// provider failure returns -1 with output untouched. Refreshes queries without
	/// integration, waking sleepers or consuming pair events. Main thread only.
	public abstract int32 RaycastAll(Vector2 origin, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits);
	/// Returns total count, possibly greater than the supplied buffer; -1 for an invalid query.
	public abstract int32 QueryShape(PhysicsBodyDesc2D shape, Vector2 direction, float distance, uint32 mask,
		uint32 exclude, bool sensors, Span<PhysicsQueryHit2D> hits);
	public abstract int32 DebugLines(uint32 mode, Span<PhysicsDebugLine2D> lines);
	public abstract int32 Contacts(Span<PhysicsContact2D> contacts);
	/// Nonconsuming; count may exceed capacity. Replaced by the next successful
	/// Step, appended by RefreshContacts; queries and invalid calls preserve it.
	public abstract int32 PairEvents(Span<PhysicsPairEvent2D> events);
	public abstract uint32 CreateJoint(uint32 a, uint32 b, PhysicsJointKind2D kind, Vector2 anchorA,
		Vector2 anchorB, float length, float stiffness, float damping, bool collide);
	/// Independent body-local anchor poses (metres/radians). Constrains the two
	/// world anchor poses to coincide, retaining the chosen relative body rotation.
	/// Creation does not teleport either body. Requires a dynamic endpoint; zero
	/// on invalid frames/handles/provider failure. Original Fixed uses zero angles.
	public abstract uint32 CreateFixedJoint(uint32 a, uint32 b, PhysicsPose2D frameA,
		PhysicsPose2D frameB, bool collide);
	/// Independent body-local anchors and finite nonzero axis directions (any length).
	/// Travel is anchor separation along A's world axis; aligned joint frames lock
	/// relative rotation. Zero on invalid settings/handles/provider failure.
	public abstract uint32 CreateSliderJoint(uint32 a, uint32 b, Vector2 anchorA, Vector2 anchorB,
		Vector2 axisA, Vector2 axisB, bool collide);
	/// Atomically replace hinge/slider limits and motor, retain anchors and contact
	/// policy, clear cached impulses and queue bodies to wake at the next solve. Rejection preserves state.
	public abstract PhysicsJointError2D ConfigureJoint(uint32 joint, PhysicsJointControls2D controls);
	/// 1 live, 0 absent, -1 unavailable. Read-only, main thread between solves.
	public abstract int JointStatus(uint32 joint);
	public abstract bool DestroyJoint(uint32 joint);

	public abstract bool DestroyBody(uint32 body);
	public abstract bool GetPose(uint32 body, out PhysicsPose2D pose);
	public abstract bool SetPose(uint32 body, PhysicsPose2D pose);
	public abstract bool SetGravity(Vector2 gravity);
	public abstract bool Step(float deltaTime);
	/// Query-only refresh preserves pending insertion/pose flags before a solve.
	public abstract bool PrepareQueries();
	/// Post-solve only: refresh followers' contacts without integrating a second time.
	public abstract bool RefreshContacts();
	/// Current overlap/contact state, consumed after fixed steps; no gameplay dispatch.
	public abstract bool PairTouching(uint32 a, uint32 b, bool sensor);
	/// Active nonsensor contact peers of one body in the current narrow phase, in
	/// ascending body-id order and deduplicated across its colliders. Returns the
	/// total count, possibly greater than the span's capacity; -1 for an invalid/
	/// stale/foreign body or provider failure. Reads the last detection only:
	/// callers that moved bodies refresh detection first. No integration, waking
	/// or event consumption, so this is safe inside the post-solve follower phase.
	public abstract int32 ProbeBodyContacts(uint32 body, Span<PhysicsContactPeer2D> peers);
	/// Whether SaveState and RestoreState are exact, which rollback in lockstep networking needs: stepping again from a
	/// restored state gives bit for bit what it gave before, on any machine.
	public virtual bool CanLockstep => false;
	/// The world's whole state. `shared` makes it one that another machine can take up.
	public virtual bool SaveState(List<uint8> into, bool shared = false) => false;
	/// Puts a state back. A local one wants the same bodies and joints as when it was saved. For a shared one `handles`
	/// gives, for each body and joint of the sender's, this world's own handle for the same thing: the handles here stay
	/// as they were, and whatever either side has alone is gone afterwards. False changes nothing.
	public virtual bool RestoreState(Span<uint8> state, Dictionary<uint32, uint32> handles = null) => false;
	/// Wakes a live body without moving it. True for a dynamic body now awake or a
	/// static/kinematic handle; false for an invalid/stale/foreign handle or
	/// provider failure. Does not detect or integrate.
	public abstract bool WakeBody(uint32 body);
	/// Closest nonsensor hit. Direction must be normalized; zero means no hit.
	public abstract uint32 Raycast(Vector2 origin, Vector2 direction, float distance, out float hitDistance);
}

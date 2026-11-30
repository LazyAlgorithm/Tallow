using System;

namespace Tallow;

/// Authored validation and the transient synchronization status. `Synchronized`
/// is not an error: it means the scene holds a live provider body for the entity.
/// Pose ownership/shared commit remain a later coordinator, so these handles still
/// expose no pose or simulation actions of their own.
enum PhysicsAuthoringError2D
{
	None, UnsupportedSchema, InvalidMotion, InvalidMass, InvalidGravity,
	InvalidDamping, InvalidShape, InvalidGeometry, InvalidMaterial, InvalidJoint,
	InvalidAnchor, InvalidAxis, InvalidDistance, InvalidControls, SynchronizationPending,
	InvalidTransform, InvalidParent, UnsupportedFrame, UnsupportedScale, UnsupportedConstraint,
	Synchronized
}

/// Persistent planar settings on the same entity as RigidbodyData, if present.
/// Provider handles, velocities and contact caches never belong in this data.
[Component, HandleData]
struct Rigidbody2DData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	public PhysicsMotion bodyType = .Dynamic;
	public float mass = 1, gravityScale = 1, linearDamping = 0, angularDamping = 0;
	public bool allowSleeping = true, continuousCollision = false, freezeRotation = false;
	public this() { }
}

[Component, HandleFields]
struct Rigidbody2D : ComponentHandle<Rigidbody2DData>
{
	public PhysicsAuthoringError2D ValidationError => PhysicsAuthoring2D.Validate(Data);
	public PhysicsAuthoringError2D SimulationStatus => PhysicsAuthoring2D.Status(GameObject, ValidationError);
}

/// One primitive, in local metres. Capsule halfExtents.y is half the straight
/// section, in addition to its radius. Filters are dimension-local bitsets.
/// A collider on the Rigidbody2D's own object is that body's creation collider;
/// colliders on descendant objects without their own Rigidbody2D join the nearest
/// ancestor body as additional colliders, and `mass` is then this collider's
/// share of the body's total (the body's own collider uses Rigidbody2D.mass).
[Component, HandleData]
struct Collider2DData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	public PhysicsShape2D shape = .Box;
	public Vector2 center = .Zero, halfExtents = .(0.5f,0.5f);
	public float radius = 0.5f;
	/// Kilograms contributed by this additional collider; unused on the body's own
	/// object, whose collider keeps the body-level Rigidbody2D.mass contract.
	public float mass = 1;
	public bool isTrigger = false;
	public uint32 membership = 1, mask = uint32.MaxValue;
	public float friction = 0.5f, bounciness = 0;
	public PhysicsMaterialCombine frictionCombine = .Average, restitutionCombine = .Average;
	public this() { }
}

[Component, HandleFields]
struct Collider2D : ComponentHandle<Collider2DData>
{
	public PhysicsAuthoringError2D ValidationError => PhysicsAuthoring2D.Validate(Data);
	public PhysicsAuthoringError2D SimulationStatus => PhysicsAuthoring2D.ColliderStatus(GameObject, ValidationError);
}

/// Local anchors in metres. Hinge limits/targets use degrees and degrees/second;
/// slider limits/targets use metres and metres/second. Native conversion is a
/// preparation step, never a rewrite of these saved values.
[Component, HandleData]
struct Joint2DData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	public PhysicsJointKind2D kind = .Hinge;
	public ObjectRef<Rigidbody2D> connectedTo = .();
	public Vector2 anchor = .Zero, connectedAnchor = .Zero, axis = .(1,0), connectedAxis = .(1,0);
	/// Fixed-joint local frame angles, in degrees.
	public float angle = 0, connectedAngle = 0;
	public float distance = 1, stiffness = 0, damping = 0;
	public bool collideConnected = false, limitEnabled = false, motorEnabled = false;
	public float minimum = 0, maximum = 0, targetPosition = 0, targetVelocity = 0, motorStiffness = 0, motorDamping = 0, maxForce = 0;
	public this() { }
}

[Component, HandleFields]
struct Joint2D : ComponentHandle<Joint2DData>
{
	public Rigidbody2D ConnectedTo
	{
		get => Tallow.GameObject.ComponentOn<Rigidbody2D>(connectedTo.Object(Scene));
		set => connectedTo = value;
	}
	public PhysicsAuthoringError2D ValidationError => PhysicsAuthoring2D.Validate(Data);
	public PhysicsAuthoringError2D SimulationStatus => PhysicsAuthoring2D.JointStatus(GameObject, ValidationError);
}

/// Shared, side-effect-free configuration preflight. Invalid values are retained
/// for editing/diagnosis, never clamped into a different authored configuration.
static class PhysicsAuthoring2D
{
	static bool Finite(Vector2 v) => v.x.IsFinite && v.y.IsFinite;
	static bool Nonnegative(float v) => v.IsFinite && v >= 0;
	static bool Positive(float v) => v.IsFinite && v > 0;
	static bool Combine(PhysicsMaterialCombine v) => (int32)v >= 0 && (int32)v <= 3;

	/// Per-handle runtime status. Validation errors are reported unchanged; a valid
	/// body reports Synchronized only while the scene's automatic synchronizer holds
	/// a live owned assignment on this same entity.
	public static PhysicsAuthoringError2D Status(GameObject gameObject, PhysicsAuthoringError2D validation)
	{
		if (validation != .None) return validation;
		if (gameObject == null || gameObject.IsDestroyed) return .SynchronizationPending;
		let scene = gameObject.Scene;
		if (scene == null || scene.World.IsDeferred) return .SynchronizationPending;
		let entity = gameObject.Entity;
		if (!scene.World.IsAlive(entity) || !scene.World.Has<PhysicsOwnedBody2D>(entity))
			return .SynchronizationPending;
		return .Synchronized;
	}

	/// The object providing a collider's body: itself or the nearest ancestor with a
	/// Rigidbody2D, regardless of that body's enabled state. Null when there is none.
	public static GameObject BodyOf(GameObject gameObject)
	{
		var transform = gameObject?.Transform;
		while (transform != null)
		{
			let obj = transform.GameObject;
			if (obj == null || obj.IsDestroyed) return null;
			if (obj.HasComponent<Rigidbody2D>()) return obj;
			transform = transform.Parent;
		}
		return null;
	}

	/// Joint diagnostics: valid data is Synchronized only while the scene's
	/// automatic synchronizer holds a live owned joint on this same entity. An
	/// endpoint the shared pose coordinator drives as a follower reports
	/// UnsupportedConstraint: the joint exists, but the commit owns that pose and
	/// the planar solver cannot make the joint's limits authoritative.
	public static PhysicsAuthoringError2D JointStatus(GameObject gameObject, PhysicsAuthoringError2D validation)
	{
		if (validation != .None) return validation;
		if (gameObject == null || gameObject.IsDestroyed) return .SynchronizationPending;
		let scene = gameObject.Scene;
		if (scene == null || scene.World.IsDeferred) return .SynchronizationPending;
		let entity = gameObject.Entity;
		if (!scene.World.IsAlive(entity) || !scene.World.Has<PhysicsOwnedJoint2D>(entity))
			return .SynchronizationPending;
		let joint = gameObject.GetComponent<Joint2D>();
		let target = joint.Data.connectedTo.Object(scene);
		if (scene.PoseCoordinator.IsPlanarFollower(gameObject) || scene.PoseCoordinator.IsPlanarFollower(target))
			return .UnsupportedConstraint;
		return .Synchronized;
	}

	/// Collider diagnostics: valid data is Synchronized only while its owning body
	/// holds a live owned assignment that includes this collider. The body's own
	/// object and additional descendant colliders report identically.
	public static PhysicsAuthoringError2D ColliderStatus(GameObject gameObject, PhysicsAuthoringError2D validation)
	{
		if (validation != .None) return validation;
		if (gameObject == null || gameObject.IsDestroyed) return .SynchronizationPending;
		let scene = gameObject.Scene;
		if (scene == null || scene.World.IsDeferred) return .SynchronizationPending;
		let body = BodyOf(gameObject);
		if (body == null) return .SynchronizationPending;
		let entity = body.Entity;
		if (!scene.World.IsAlive(entity) || !scene.World.Has<PhysicsOwnedBody2D>(entity))
			return .SynchronizationPending;
		return scene.OwnedBodies2D.Includes(entity, gameObject.Entity) ? .Synchronized : .SynchronizationPending;
	}

	public static PhysicsAuthoringError2D Validate(Rigidbody2DData data)
	{
		if (data.schemaVersion != 1) return .UnsupportedSchema;
		if (data.bodyType != .Static && data.bodyType != .Dynamic && data.bodyType != .Kinematic) return .InvalidMotion;
		if (!Positive(data.mass)) return .InvalidMass;
		if (!data.gravityScale.IsFinite) return .InvalidGravity;
		if (!Nonnegative(data.linearDamping) || !Nonnegative(data.angularDamping)) return .InvalidDamping;
		return .None;
	}

	public static PhysicsAuthoringError2D Validate(Collider2DData data)
	{
		if (data.schemaVersion != 1) return .UnsupportedSchema;
		if ((int32)data.shape < 0 || (int32)data.shape > 2) return .InvalidShape;
		if (!Finite(data.center) || !Finite(data.halfExtents) || !Positive(data.radius) ||
			data.halfExtents.x <= 0 || data.halfExtents.y < 0 ||
			(data.shape == .Box && data.halfExtents.y == 0)) return .InvalidGeometry;
		if (!Positive(data.mass)) return .InvalidMass;
		if (!Nonnegative(data.friction) || !Nonnegative(data.bounciness) || data.bounciness > 1 ||
			!Combine(data.frictionCombine) || !Combine(data.restitutionCombine)) return .InvalidMaterial;
		return .None;
	}

	public static PhysicsAuthoringError2D Validate(Joint2DData data)
	{
		if (data.schemaVersion != 1) return .UnsupportedSchema;
		if ((int32)data.kind < 0 || (int32)data.kind > 4) return .InvalidJoint;
		if (!Finite(data.anchor) || !Finite(data.connectedAnchor) || !data.angle.IsFinite || !data.connectedAngle.IsFinite) return .InvalidAnchor;
		if (!Finite(data.axis) || !Finite(data.connectedAxis) ||
			(data.kind == .Slider && (data.axis == .Zero || data.connectedAxis == .Zero))) return .InvalidAxis;
		if (!Nonnegative(data.distance) || !Nonnegative(data.stiffness) || !Nonnegative(data.damping)) return .InvalidDistance;
		if (!data.minimum.IsFinite || !data.maximum.IsFinite || data.minimum > data.maximum ||
			!data.targetPosition.IsFinite || !data.targetVelocity.IsFinite ||
			!Nonnegative(data.motorStiffness) || !Nonnegative(data.motorDamping) || !Nonnegative(data.maxForce)) return .InvalidControls;
		// Motors and limits are available only on hinges/sliders at this pin.
		if ((data.limitEnabled || data.motorEnabled) && data.kind != .Hinge && data.kind != .Slider) return .InvalidControls;
		return .None;
	}
}

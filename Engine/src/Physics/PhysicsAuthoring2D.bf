using System;
using System.Collections;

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
	public PhysicsNetworkSupport2D NetworkSupport => PhysicsNetwork2D.Support(Scene);

	/// A selected body outlines the descendant colliders its composite is generated
	/// from; its own collider is drawn by that Collider2D.
	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		if (selected && Tallow.GameObject.ComponentOn<Rigidbody2D>(gameObject))
			PhysicsAuthoring2D.DrawComposite(gameObject);
	}
}

/// One primitive, in local metres. Capsule halfExtents.y is half the straight
/// section, in addition to its radius. Polygon (the convex hull of `points`, at
/// least 3 not all on one line) and EdgeChain (an open strip through `points`, at
/// least 2, consecutive points distinct) take up to PhysicsPoints2D.Capacity
/// points relative to `center`, and any XY scale. Filters are dimension-local bitsets.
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
	/// Polygon/EdgeChain points relative to `center`, in object-local metres. The
	/// data owns the list (HandleComponents.OwnLists): the engine copies and frees it
	/// with the component.
	public List<Vector2> points = new .();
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

	/// The authored shape's outline, only while selected (as the 3D colliders').
	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		if (!selected)
			return;
		let collider = Tallow.GameObject.ComponentOn<Collider2D>(gameObject);
		if (collider)
			PhysicsAuthoring2D.DrawCollider(gameObject, collider.Data);
	}

	static void OnRemove(void* world, uint64 entity) => HandleComponents.FreeLists(world, entity, typeof(Collider2D));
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

	/// The local anchor, its axis and the line to the other body's anchor, only while selected.
	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		if (!selected)
			return;
		let joint = Tallow.GameObject.ComponentOn<Joint2D>(gameObject);
		if (joint)
			PhysicsAuthoring2D.DrawJoint(gameObject, joint.Data);
	}
}

/// An authored collider as the provider builds it: the scaled primitive in the world plane.
/// The Scene view draws, picks and frames through this same prepared shape.
struct PhysicsColliderWorld2D
{
	public PhysicsShape2D shape = .Box;
	public Vector2 halfExtents = .Zero;
	public float radius = 0;
	/// Polygon/EdgeChain points, scaled (and mirrored) as the provider builds them,
	/// relative to `position` in the collider's own rotated frame.
	public PhysicsPoints2D points = default;
	/// Centre of the primitive on the object's plane (world XY, the object's Z).
	public Vector3 position = .Zero;
	/// World planar angle from +X to +Y, including any collider-local angle.
	public float angle = 0;
	public this() { }
}

/// A Scene-view drag point on an authored collider, in object-local metres: the axes
/// `center`, `halfExtents` and `radius` are written in.
enum PhysicsColliderHandle2DKind { None, Center, Corner, CircleRim, CapsuleCap, CapsuleSide, Vertex }

struct PhysicsColliderHandle2D
{
	public PhysicsColliderHandle2DKind kind = .None;
	public Vector2 local = .Zero;
	/// The point's index for a Vertex handle; -1 otherwise.
	public int32 index = -1;
	public this() { }
}

/// Shared, side-effect-free configuration preflight. Invalid values are retained
/// for editing/diagnosis, never clamped into a different authored configuration.
static class PhysicsAuthoring2D
{
	/// The smallest written extent: validation keeps a box and a circle strictly positive,
	/// so a drag onto the centre stops here instead of leaving editing with invalid data.
	const float MinimumExtent2D = 0.001f;

	static bool Finite(Vector2 v) => v.x.IsFinite && v.y.IsFinite;
	static bool Nonnegative(float v) => v.IsFinite && v >= 0;
	static bool Positive(float v) => v.IsFinite && v > 0;
	static bool Combine(PhysicsMaterialCombine v) => (int32)v >= 0 && (int32)v <= 3;
	/// Scene-view reach of an edge chain, which has no inside, in world metres.
	const float ChainPickDistance = 0.05f;

	/// Polygon and EdgeChain are built from points instead of extents.
	public static bool IsPointShape(PhysicsShape2D shape) => shape == .Polygon || shape == .EdgeChain;

	static float Cross(Vector2 a, Vector2 b) => a.x*b.y - a.y*b.x;

	/// Point-shape geometry the provider accepts: enough finite points within the
	/// capacity, a polygon whose hull has area, a chain without repeated neighbours.
	/// Tolerances are relative to the points' extent so the check is scale-free.
	public static bool ValidPoints(PhysicsShape2D shape, PhysicsPoints2D points)
	{
		if (!IsPointShape(shape) || points.count < (shape == .Polygon ? 3 : 2) || points.count > PhysicsPoints2D.Capacity)
			return false;
		float extent = 0;
		for (int i < points.count)
		{
			let p = points.points[i];
			if (!Finite(p)) return false;
			extent = Math.Max(extent, Math.Max(Math.Abs(p.x - points.points[0].x), Math.Abs(p.y - points.points[0].y)));
		}
		if (!(extent > 0) || !extent.IsFinite) return false;
		if (shape == .EdgeChain)
		{
			for (int i = 1; i < points.count; i++)
			{
				let d = points.points[i] - points.points[i - 1];
				if (Math.Max(Math.Abs(d.x), Math.Abs(d.y)) <= 1.0e-6f * extent) return false;
			}
			return true;
		}
		// The farthest point from the first spans the hull; any point off that line gives it area.
		var far = points.points[0];
		for (int i < points.count)
			if ((points.points[i] - points.points[0]).LengthSquared > (far - points.points[0]).LengthSquared)
				far = points.points[i];
		let axis = far - points.points[0];
		for (int i < points.count)
			if (Math.Abs(Cross(axis, points.points[i] - points.points[0])) > 1.0e-6f * extent * extent)
				return true;
		return false;
	}

	/// The authored collider as preparation geometry. Points beyond the capacity are
	/// left out (count 0), which validation reports as InvalidGeometry.
	public static PhysicsColliderGeometry2D Geometry(Collider2DData data)
	{
		PhysicsColliderGeometry2D geometry = .();
		geometry.shape = data.shape; geometry.center = data.center;
		geometry.halfExtents = data.halfExtents; geometry.radius = data.radius;
		if (IsPointShape(data.shape) && data.points != null && data.points.Count <= PhysicsPoints2D.Capacity)
		{
			geometry.points.count = (int32)data.points.Count;
			for (int i < data.points.Count)
				geometry.points.points[i] = data.points[i];
		}
		return geometry;
	}

	/// The convex hull of the points, counter-clockwise (monotone chain): what the
	/// provider builds for a Polygon, so the outline and picking match it.
	public static void Hull(PhysicsPoints2D points, List<Vector2> hull)
	{
		hull.Clear();
		let sorted = scope List<Vector2>();
		for (int i < points.count) sorted.Add(points.points[i]);
		sorted.Sort(scope (a, b) => a.x != b.x ? a.x <=> b.x : a.y <=> b.y);
		if (sorted.Count < 3) { hull.AddRange(sorted); return; }
		for (int pass < 2)
		{
			let start = hull.Count;
			for (int k < sorted.Count)
			{
				let p = pass == 0 ? sorted[k] : sorted[sorted.Count - 1 - k];
				while (hull.Count >= start + 2 && Cross(hull[hull.Count - 1] - hull[hull.Count - 2], p - hull[hull.Count - 2]) <= 0)
					hull.PopBack();
				hull.Add(p);
			}
			hull.PopBack();
		}
	}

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
		if (!scene.World.IsAlive(entity)) return .SynchronizationPending;
		if (!scene.World.Has<PhysicsOwnedBody2D>(entity)) return Unowned(gameObject);
		return .Synchronized;
	}

	/// Why an authored body has no provider body: the frame or compound error that makes automatic creation skip
	/// it (a tilted or sheared object, a singular parent), else SynchronizationPending.
	static PhysicsAuthoringError2D Unowned(GameObject bodyObject)
	{
		let body = bodyObject.GetComponent<Rigidbody2D>();
		let collider = bodyObject.GetComponent<Collider2D>();
		if (!body || !collider) return .SynchronizationPending;
		PhysicsPreparedBody2D prepared = default;
		let error = PhysicsBodyPreparation2D.Prepare(bodyObject.Transform, body.Data, collider.Data, out prepared);
		if (error != .None) return error;
		let colliders = scope List<PhysicsPreparedCollider2D>();
		let compound = PhysicsBodyPreparation2D.Gather(bodyObject, prepared, colliders);
		return compound != .None ? compound : .SynchronizationPending;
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
		if (!scene.World.IsAlive(entity)) return .SynchronizationPending;
		if (!scene.World.Has<PhysicsOwnedBody2D>(entity)) return Unowned(body);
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
		if ((int32)data.shape < 0 || (int32)data.shape > 4) return .InvalidShape;
		if (IsPointShape(data.shape))
		{
			if (!Finite(data.center) || data.points == null || data.points.Count > PhysicsPoints2D.Capacity ||
				!ValidPoints(data.shape, Geometry(data).points)) return .InvalidGeometry;
		}
		else if (!Finite(data.center) || !Finite(data.halfExtents) || !Positive(data.radius) ||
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

	/// The collider the provider will build: PhysicsColliderTransform2D prepares the same
	/// world pose and scaled primitive as body creation, so rotation, scale, an offset
	/// centre and a descendant collider all read correctly. Invalid authoring returns false.
	public static bool TryWorldShape(GameObject gameObject, Collider2DData data, out PhysicsColliderWorld2D world)
	{
		world = default;
		if (gameObject == null || Validate(data) != .None)
			return false;
		let geometry = Geometry(data);
		PhysicsBodyDesc2D shape = default; Vector2 center; float localAngle;
		if (PhysicsColliderTransform2D.Prepare(gameObject.Transform, geometry, out shape, out center, out localAngle) != .None)
			return false;
		let angle = shape.pose.angle;
		let offset = PhysicsPoseMath.PlanarRotation(angle) * Vector3(center.x, center.y, 0);
		// The Scene view's depth is the object's own plane, not the collider's planar XY origin.
		world.position = Vector3(shape.pose.position.x + offset.x, shape.pose.position.y + offset.y, gameObject.Transform.Position.z);
		world.angle = angle + localAngle;
		world.shape = shape.shape;
		world.halfExtents = shape.halfExtents;
		world.radius = shape.radius;
		world.points = shape.points;
		return true;
	}

	/// Draws the collider the provider will build. Invalid authoring draws nothing.
	public static void DrawCollider(GameObject gameObject, Collider2DData data)
	{
		PhysicsColliderWorld2D world;
		if (!TryWorldShape(gameObject, data, out world))
			return;
		let color = data.isTrigger ? Color(1, 0.75f, 0.2f, 1) : Color(0.5f, 1, 0.5f, 1);
		let rotation = PhysicsPoseMath.PlanarRotation(world.angle);
		switch (world.shape)
		{
		case .Box: Polygon(world.position, rotation, world.halfExtents, color);
		case .Circle: Gizmos.Lines.Circle(world.position, .Forward, world.radius, color);
		case .Capsule: Capsule(world.position, rotation, world.halfExtents.y, world.radius, color);
		case .Polygon:
			let hull = scope List<Vector2>();
			Hull(world.points, hull);
			for (int i < hull.Count)
				Gizmos.Lines.Line(world.position + rotation * Vector3(hull[i].x, hull[i].y, 0),
					world.position + rotation * Vector3(hull[(i + 1) % hull.Count].x, hull[(i + 1) % hull.Count].y, 0), color);
		case .EdgeChain:
			for (int i = 1; i < world.points.count; i++)
				Gizmos.Lines.Line(world.position + rotation * Vector3(world.points.points[i - 1].x, world.points.points[i - 1].y, 0),
					world.position + rotation * Vector3(world.points.points[i].x, world.points.points[i].y, 0), color);
		}
	}

	/// Outlines of every additional collider in a body's generated composite, each in
	/// its own trigger/solid colour. Invalid members draw nothing.
	public static void DrawComposite(GameObject bodyObject)
	{
		let members = scope List<GameObject>();
		PhysicsBodyPreparation2D.Members(bodyObject, members);
		for (let member in members)
			DrawCollider(member, member.GetComponent<Collider2D>().Data);
	}

	/// World bounds of a body's own collider and its generated composite, for framing.
	public static Bounds CompositeBounds(GameObject bodyObject)
	{
		var bounds = Bounds.Empty;
		if (bodyObject == null || bodyObject.IsDestroyed) return bounds;
		let own = bodyObject.GetComponent<Collider2D>();
		if (own) bounds.EncapsulateBounds(WorldBounds(bodyObject, own.Data));
		let members = scope List<GameObject>();
		PhysicsBodyPreparation2D.Members(bodyObject, members);
		for (let member in members)
			bounds.EncapsulateBounds(WorldBounds(member, member.GetComponent<Collider2D>().Data));
		return bounds;
	}

	/// Distance along a Scene-view ray to the authored collider's planar shape, or -1 on a
	/// miss. The ray must cross the object's XY plane; points outside the shape miss.
	public static float Pick(GameObject gameObject, Collider2DData data, Ray ray)
	{
		PhysicsColliderWorld2D world;
		if (!TryWorldShape(gameObject, data, out world) || Math.Abs(ray.direction.z) < 1.0e-9f)
			return -1;
		let t = (world.position.z - ray.origin.z) / ray.direction.z;
		if (t < 0)
			return -1;
		let point = ray.GetPoint(t);
		let delta = PhysicsPoseMath.PlanarRotation(-world.angle) * (point - world.position);
		let local = Vector2(delta.x, delta.y);
		bool inside;
		switch (world.shape)
		{
		case .Box:
			inside = Math.Abs(local.x) <= world.halfExtents.x && Math.Abs(local.y) <= world.halfExtents.y;
		case .Circle:
			inside = local.Length <= world.radius;
		case .Polygon:
			let hull = scope List<Vector2>();
			Hull(world.points, hull);
			inside = hull.Count >= 3;
			for (int i < hull.Count)
				if (Cross(hull[(i + 1) % hull.Count] - hull[i], local - hull[i]) < 0)
					inside = false;
		case .EdgeChain:
			inside = false;
			for (int i = 1; i < world.points.count; i++)
			{
				let a = world.points.points[i - 1];
				let ab = world.points.points[i] - a;
				let along = Math.Clamp(Vector2.Dot(local - a, ab) / ab.LengthSquared, 0, 1);
				if ((local - (a + ab * along)).Length <= ChainPickDistance)
					inside = true;
			}
		default:
			// Capsule-Y: the straight section runs along local Y.
			let y = Math.Clamp(local.y, -world.halfExtents.y, world.halfExtents.y);
			inside = (local - Vector2(0, y)).Length <= world.radius;
		}
		return inside ? (point - ray.origin).Length : -1;
	}

	/// The world box round the authored collider's planar shape, for framing the view.
	public static Bounds WorldBounds(GameObject gameObject, Collider2DData data)
	{
		PhysicsColliderWorld2D world;
		if (!TryWorldShape(gameObject, data, out world))
			return .Empty;
		if (IsPointShape(world.shape))
		{
			let pointRotation = PhysicsPoseMath.PlanarRotation(world.angle);
			var pointBounds = Bounds.Empty;
			for (int i < world.points.count)
				pointBounds.Encapsulate(world.position + pointRotation * Vector3(world.points.points[i].x, world.points.points[i].y, 0));
			return pointBounds;
		}
		if (world.shape == .Circle)
			return .(world.position - Vector3(world.radius, world.radius, 0), world.position + Vector3(world.radius, world.radius, 0));
		Vector2 x, y;
		switch (world.shape)
		{
		case .Box:
			x = .(world.halfExtents.x, 0); y = .(0, world.halfExtents.y);
		default:
			x = .(world.radius, 0); y = .(0, world.halfExtents.y + world.radius);
		}
		let rotation = PhysicsPoseMath.PlanarRotation(world.angle);
		var bounds = Bounds.Empty;
		for (int sx = -1; sx <= 1; sx += 2)
			for (int sy = -1; sy <= 1; sy += 2)
				bounds.Encapsulate(world.position + rotation * Vector3(x.x * sx + y.x * sy, x.y * sx + y.y * sy, 0));
		return bounds;
	}

	/// The handles that drag the authored collider: its centre, a box's four corners, a
	/// circle's rim or a capsule's two caps and both sides. Invalid authoring has none.
	public static bool Handles(Collider2DData data, List<PhysicsColliderHandle2D> handles)
	{
		handles.Clear();
		if (Validate(data) != .None)
			return false;
		handles.Add(.() { kind = .Center, local = data.center });
		switch (data.shape)
		{
		case .Box:
			for (int sx = -1; sx <= 1; sx += 2)
				for (int sy = -1; sy <= 1; sy += 2)
					handles.Add(.() { kind = .Corner, local = data.center + Vector2(data.halfExtents.x * sx, data.halfExtents.y * sy) });
		case .Circle:
			handles.Add(.() { kind = .CircleRim, local = data.center + Vector2(data.radius, 0) });
		case .Capsule:
			let cap = Vector2(0, data.halfExtents.y + data.radius);
			let side = Vector2(data.radius, 0);
			handles.Add(.() { kind = .CapsuleCap, local = data.center + cap });
			handles.Add(.() { kind = .CapsuleCap, local = data.center - cap });
			handles.Add(.() { kind = .CapsuleSide, local = data.center + side });
			handles.Add(.() { kind = .CapsuleSide, local = data.center - side });
		case .Polygon, .EdgeChain:
			for (int i < data.points.Count)
				handles.Add(.() { kind = .Vertex, local = data.center + data.points[i], index = (int32)i });
		}
		return true;
	}

	/// Moves one handle to an object-local point, writing the authored value it controls and
	/// snapping each written value to `step` when that is positive. Sizes are kept at the
	/// smallest valid value instead of becoming invalid mid-drag. Invalid authoring is left
	/// alone. Returns whether the data changed.
	public static bool ApplyHandle(ref Collider2DData data, PhysicsColliderHandle2DKind kind, Vector2 local, float step) =>
		ApplyHandle(ref data, kind, -1, local, step);

	/// As above, with the point index a Vertex handle moves. A vertex move that would
	/// make the points invalid (a flat polygon, a repeated chain neighbour) is refused.
	public static bool ApplyHandle(ref Collider2DData data, PhysicsColliderHandle2DKind kind, int index, Vector2 local, float step)
	{
		if (Validate(data) != .None)
			return false;
		float Snap(float value) => step.IsFinite && step > 0 ? Math.Round(value / step) * step : value;
		switch (kind)
		{
		case .Center:
		{
			let center = Vector2(Snap(local.x), Snap(local.y));
			if (center == data.center)
				return false;
			data.center = center;
		}
		case .Corner:
		{
			let extents = Vector2(Math.Max(MinimumExtent2D, Snap(Math.Abs(local.x - data.center.x))),
				Math.Max(MinimumExtent2D, Snap(Math.Abs(local.y - data.center.y))));
			if (extents == data.halfExtents)
				return false;
			data.halfExtents = extents;
		}
		case .CircleRim:
		{
			let radius = Math.Max(MinimumExtent2D, Snap((local - data.center).Length));
			if (radius == data.radius)
				return false;
			data.radius = radius;
		}
		case .CapsuleCap:
		{
			let half = Math.Max(0, Snap(Math.Abs(local.y - data.center.y) - data.radius));
			if (half == data.halfExtents.y)
				return false;
			data.halfExtents.y = half;
		}
		case .CapsuleSide:
		{
			let radius = Math.Max(MinimumExtent2D, Snap(Math.Abs(local.x - data.center.x)));
			if (radius == data.radius)
				return false;
			data.radius = radius;
		}
		case .Vertex:
		{
			if (!IsPointShape(data.shape) || index < 0 || index >= data.points.Count)
				return false;
			let point = Vector2(Snap(local.x), Snap(local.y)) - data.center;
			let previous = data.points[index];
			if (point == previous)
				return false;
			data.points[index] = point;
			if (Validate(data) != .None)
			{
				data.points[index] = previous;
				return false;
			}
		}
		default:
			return false;
		}
		return true;
	}

	static void Polygon(Vector3 position, Quaternion rotation, Vector2 halfExtents, Color color)
	{
		let a = position + rotation * Vector3(-halfExtents.x, -halfExtents.y, 0);
		let b = position + rotation * Vector3(halfExtents.x, -halfExtents.y, 0);
		let c = position + rotation * Vector3(halfExtents.x, halfExtents.y, 0);
		let d = position + rotation * Vector3(-halfExtents.x, halfExtents.y, 0);
		Gizmos.Lines.Line(a, b, color); Gizmos.Lines.Line(b, c, color);
		Gizmos.Lines.Line(c, d, color); Gizmos.Lines.Line(d, a, color);
	}

	/// A capsule's outline: its straight Y section takes halfExtents.y each way from the centre,
	/// with a radius arc at each end (matching the provider's capsule-Y primitive).
	static void Capsule(Vector3 position, Quaternion rotation, float halfStraight, float radius, Color color, int segments = 8)
	{
		let start = position + rotation * Vector3(radius, halfStraight, 0);
		var previous = start;
		for (int i = 1; i <= segments; i++)
		{
			let angle = Math.PI_f * (float)i / segments;
			let point = position + rotation * Vector3(Math.Cos(angle) * radius, halfStraight + Math.Sin(angle) * radius, 0);
			Gizmos.Lines.Line(previous, point, color);
			previous = point;
		}
		let left = position + rotation * Vector3(-radius, -halfStraight, 0);
		Gizmos.Lines.Line(previous, left, color);
		previous = left;
		for (int i = 1; i <= segments; i++)
		{
			let angle = Math.PI_f + Math.PI_f * (float)i / segments;
			let point = position + rotation * Vector3(Math.Cos(angle) * radius, -halfStraight + Math.Sin(angle) * radius, 0);
			Gizmos.Lines.Line(previous, point, color);
			previous = point;
		}
		Gizmos.Lines.Line(previous, start, color);
	}

	/// The anchor, its local axis and the line to the connected body's anchor.
	public static void DrawJoint(GameObject gameObject, Joint2DData data)
	{
		if (Validate(data) != .None)
			return;
		let transform = gameObject.Transform;
		let point = transform.TransformPoint(Vector3(data.anchor.x, data.anchor.y, 0));
		let color = Color(1, 0.7f, 0.2f, 1);
		Gizmos.Lines.Sphere(point, 0.08f, color);
		let axis = Vector3(data.axis.x, data.axis.y, 0);
		if (axis.LengthSquared > 0)
			Gizmos.Lines.Line(point, point + transform.Rotation * axis.Normalized * 0.4f, color);
		let target = Tallow.GameObject.ComponentOn<Rigidbody2D>(data.connectedTo.Object(gameObject.Scene));
		if (target)
			Gizmos.Lines.Line(point, target.GameObject.Transform.TransformPoint(Vector3(data.connectedAnchor.x, data.connectedAnchor.y, 0)),
				Color(1, 0.7f, 0.2f, 0.5f));
	}
}

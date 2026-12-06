using System;
using System.Collections;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D.Bodies;

public enum BodyFlags : uint8
{
	None = 0,
	IsStatic = 1,
	FreezeRotation = 2,
	IsSleeping = 4,
	// Past PhysicsWorld.maxCoordinate (or non-finite): frozen out of the solve.
	OutOfWorld = 8,
	// Per-axis position locks: that velocity component is zeroed every tick.
	LockX = 16,
	LockY = 32,
	// Continuous collision against other dynamic bodies too (see SolveContinuous).
	Continuous = 64
}

// Per-body mass overrides and speed caps (0 = off). massOverrides bit 0 keeps
// centersOfMass authoritative, bit 1 keeps inertias authoritative.
[System.Reflect(.NonStaticFields)]
public struct BodyExtras
{
	public float additionalMass;
	public float maxLinearSpeed;
	public float maxAngularSpeed;
	public uint8 massOverrides;
	// Sleep policy; 0 thresholds mean the PhysicsSettings defaults.
	public bool disallowSleep;
	public float sleepLinearSpeed;
	public float sleepAngularSpeed;
	public float sleepTime;
	// Inverted effector mask, so the zero default accepts every layer.
	public uint32 ignoredEffectors;
	// Ticks left after the current one before a kinematic target is reached.
	public int32 targetDelay;
	// Platform snap (see PlatformSnap.bf): opt-in, the platform ridden and its velocity there.
	public bool snapToPlatform;
	public BodyId platform;
	public Vector2D platformVelocity;
}

// How a body's mass is chosen. Explicit uses the mass passed to Create/SetMass
// and shares it across shapes by area * density. Density derives the total mass
// from the attached shapes (sum of area * density), Box2D-style; SetMass switches
// the body back to Explicit so a hand-picked mass is never overwritten.
public enum MassMode : uint8
{
	Explicit = 0,
	Density = 1
}

// Motion model. Static/Dynamic mirror BodyFlags.IsStatic (kept as a compatibility
// view); Kinematic bodies have infinite mass, ignore forces and contacts, and are
// moved only by velocity or by a kinematic target.
public enum BodyMotion : uint8
{
	Static = 0,
	Kinematic = 1,
	Dynamic = 2
}

public struct BodyTransform
{
	public Vector2D position;
	public float rotation;

	public this(Vector2D position, float rotation)
	{
		this.position = position;
		this.rotation = rotation;
	}
}

// Structure of Arrays body storage. Slots are indexed by BodyId.index and reused
// through a free list, so the simulation data stays contiguous and cache friendly.
// Collider shapes live in ShapeStorage and are linked per body through an
// intrusive shape list; this class owns the compound mass, damping, force and
// AABB state derived from them.
public class BodyStorage
{
	public ShapeStorage shapes;

	public List<Vector2D> positions = new .() ~ delete _;
	public List<Vector2D> prevPositions = new .() ~ delete _;
	public List<Vector2D> velocities = new .() ~ delete _;
	public List<float> rotations = new .() ~ delete _;
	public List<float> prevRotations = new .() ~ delete _;
	public List<float> angularVelocities = new .() ~ delete _;
	public List<float> masses = new .() ~ delete _;
	public List<float> invMasses = new .() ~ delete _;
	public List<float> inertias = new .() ~ delete _;
	public List<float> invInertias = new .() ~ delete _;
	public List<Vector2D> centersOfMass = new .() ~ delete _;
	public List<float> gravityScales = new .() ~ delete _;
	public List<float> linearDampings = new .() ~ delete _;
	public List<float> angularDampings = new .() ~ delete _;
	public List<BodyExtras> extras = new .() ~ delete _;
	public List<Vector2D> forces = new .() ~ delete _;
	public List<float> torques = new .() ~ delete _;
	public List<float> sleepTimers = new .() ~ delete _;
	public List<AABB> bodyAABBs = new .() ~ delete _;
	public List<BodyFlags> flags = new .() ~ delete _;
	public List<MassMode> massModes = new .() ~ delete _;
	public List<BodyMotion> motions = new .() ~ delete _;
	public List<bool> hasTargets = new .() ~ delete _;
	public List<Vector2D> targetPositions = new .() ~ delete _;
	public List<float> targetRotations = new .() ~ delete _;
	public List<ColliderType> colliderTypes = new .() ~ delete _;
	public List<uint32> generations = new .() ~ delete _;
	// World-scoped never-reused token per slot (valid while active).
	public List<uint32> tokens = new .() ~ delete _;
	public List<bool> active = new .() ~ delete _;

	// Head of the per-body intrusive joint list maintained by JointStorage
	// (-1 when the body has no joints). JointStorage walks this list for
	// collideConnected broadphase rejection and for sleep-island joint edges.
	public List<int> firstJointIndices = new .() ~ delete _;

	// Interpolation snapshots: backBuffer is the previous step, frontBuffer is the current step.
	public List<BodyTransform> frontBuffer = new .() ~ delete _;
	public List<BodyTransform> backBuffer = new .() ~ delete _;
	// Spawned or teleported since the last publish: that step must not interpolate.
	// Render data like the buffers: snapshotted, never hashed.
	public List<bool> teleported = new .() ~ delete _;

	public List<int> freeSlots = new .() ~ delete _;

	// Bumped when slot membership, or a static body's pose or shapes, changes.
	// While it is unchanged, per-step passes only visit MovingSlots.
	public int staticRevision = 1;
	private List<int> movingSlots = new .() ~ delete _;
	private int movingRevision;
	private int aabbRevision;
	private int publishRevision;

	// Active non-static slots, ascending.
	public List<int> MovingSlots
	{
		get
		{
			if (movingRevision != staticRevision)
			{
				movingSlots.Clear();
				for (int i = 0; i < generations.Count; i++)
				{
					if (active[i] && !flags[i].HasFlag(.IsStatic))
						movingSlots.Add(i);
				}
				movingRevision = staticRevision;
			}
			return movingSlots;
		}
	}

	public bool StaticAABBsStale => aabbRevision != staticRevision;

	// Call after every active slot's AABB was recomputed.
	public void MarkAABBsCurrent()
	{
		aabbRevision = staticRevision;
	}

	private void TouchStatic(int index)
	{
		if (flags[index].HasFlag(.IsStatic))
			staticRevision++;
	}

	public this(ShapeStorage shapes)
	{
		this.shapes = shapes;
	}

	// Set by Create, cleared by Step; RefreshContacts refuses while true. Not snapshotted.
	public bool hasNewBodies;

	public BodyId Create(Vector2D position, float mass, bool isStatic, float gravityScale, bool freezeRotation,
		bool computeMassFromDensity = false)
		=> CreateWithToken(position, mass, isStatic, gravityScale, freezeRotation, computeMassFromDensity, 0);

	private BodyId CreateWithToken(Vector2D position, float mass, bool isStatic, float gravityScale, bool freezeRotation,
		bool computeMassFromDensity, uint32 reservedToken)
	{
		int index = AllocateSlot(reservedToken);
		hasNewBodies = true;

		shapes.RemoveShapesOfBody(index);

		active[index] = true;
		positions[index] = position;
		prevPositions[index] = position;
		velocities[index] = .Zero;
		rotations[index] = 0.0f;
		prevRotations[index] = 0.0f;
		angularVelocities[index] = 0.0f;
		masses[index] = mass;
		invMasses[index] = 1.0f;
		inertias[index] = 0.0f;
		invInertias[index] = 0.0f;
		centersOfMass[index] = .Zero;
		gravityScales[index] = gravityScale;
		linearDampings[index] = 0.0f;
		angularDampings[index] = PhysicsSettings.DefaultAngularDamping;
		extras[index] = .();
		forces[index] = .Zero;
		torques[index] = 0.0f;
		sleepTimers[index] = 0.0f;
		bodyAABBs[index] = .(position, position);
		flags[index] = isStatic ? BodyFlags.IsStatic : BodyFlags.None;
		if (freezeRotation)
			flags[index] = flags[index] | BodyFlags.FreezeRotation;
		massModes[index] = computeMassFromDensity ? .Density : .Explicit;
		motions[index] = isStatic ? .Static : .Dynamic;
		hasTargets[index] = false;
		targetPositions[index] = position;
		targetRotations[index] = 0.0f;
		colliderTypes[index] = .None;
		firstJointIndices[index] = -1;
		frontBuffer[index] = .(position, 0.0f);
		backBuffer[index] = .(position, 0.0f);
		teleported[index] = true;
		staticRevision++;

		RecalculateMassData(index);
		return .((uint32)index, generations[index]);
	}

	public void Destroy(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		shapes.RemoveShapesOfBody(index);
		colliderTypes[index] = .None;
		firstJointIndices[index] = -1;
		active[index] = false;
		staticRevision++;
		generations[index]++;
		if (generations[index] == 0)
			generations[index] = 1;
		freeSlots.Add(index);
	}

	// Legacy single-shape API: replaces every shape on the body with one circle.
	public void SetCircleShape(BodyId id, CircleShape shape, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		shapes.RemoveShapesOfBody(index);
		shapes.AddCircle(index, shape, CollisionFilter.Default, density);
		AfterShapesChanged(index);
	}

	// Legacy single-shape API: replaces every shape on the body with one box.
	public void SetBoxShape(BodyId id, BoxShape shape, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		shapes.RemoveShapesOfBody(index);
		shapes.AddBox(index, shape, CollisionFilter.Default, density);
		AfterShapesChanged(index);
	}

	public ShapeId AddCircleShape(BodyId id, CircleShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddCircle(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	public ShapeId AddBoxShape(BodyId id, BoxShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddBox(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	public ShapeId AddCapsuleShape(BodyId id, CapsuleShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddCapsule(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	// Adds a polygon built by PolygonShape.TryCreate/FromPoints (keeps its radius).
	public ShapeId AddPolygonShape(BodyId id, PolygonShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index) || !shape.IsValid())
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddPolygon(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	// Validates the vertex list first; invalid polygons (too few/many vertices,
	// non-convex, collinear, duplicated) leave the body untouched.
	public ShapeId AddPolygonShape(BodyId id, Span<Vector2D> vertices, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		PolygonShape shape;
		if (!PolygonShape.TryCreate(vertices, out shape, restitution, friction))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddPolygon(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	public ShapeId AddSegmentShape(BodyId id, SegmentShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddSegment(index, shape, filter, density);
		AfterShapesChanged(index);
		return shapeId;
	}

	public ShapeId AddChainShape(BodyId id, Span<Vector2D> vertices, bool loop = false, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f, bool isTwoSided = false)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		ShapeId shapeId = shapes.AddChain(index, vertices, loop, restitution, friction, filter, density, isTwoSided);
		if (!shapeId.IsValid)
			return ShapeId.Invalid;

		AfterShapesChanged(index);
		return shapeId;
	}

	// Adds a collider described by desc, centred at `centre` and rotated by
	// localAngle about that centre (body-local frame). Local rotation is baked
	// into the stored geometry; a rotated box is stored as a 4-vertex polygon.
	public ShapeId AddCollider(BodyId id, ColliderDesc desc, Vector2D centre, ColliderSettings settings, float localAngle)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;

		float c = PhysicsMath.Cos(localAngle);
		float s = PhysicsMath.Sin(localAngle);
		bool rotated = localAngle != 0.0f;

		ShapeId shapeId = ShapeId.Invalid;
		switch (desc.type)
		{
		case .Circle:
			shapeId = shapes.AddCircle(index, CircleShape(desc.radius, settings.restitution, settings.friction, centre), settings.filter, settings.density);
		case .Box:
			if (!rotated)
				shapeId = shapes.AddBox(index, BoxShape(desc.halfExtents.x * 2.0f, desc.halfExtents.y * 2.0f, settings.restitution, settings.friction, centre), settings.filter, settings.density);
			else
			{
				Vector2D[4] corners = .(.(-desc.halfExtents.x, -desc.halfExtents.y), .(desc.halfExtents.x, -desc.halfExtents.y), .(desc.halfExtents.x, desc.halfExtents.y), .(-desc.halfExtents.x, desc.halfExtents.y));
				for (int i = 0; i < 4; i++)
					corners[i] = centre + .(corners[i].x * c - corners[i].y * s, corners[i].x * s + corners[i].y * c);
				PolygonShape poly;
				if (PolygonShape.TryCreate(corners, out poly, settings.restitution, settings.friction))
					shapeId = shapes.AddPolygon(index, poly, settings.filter, settings.density);
			}
		case .Capsule:
			{
				float h = desc.halfLength;
				Vector2D a = centre + .(-h * c, -h * s);
				Vector2D b = centre + .(h * c, h * s);
				shapeId = shapes.AddCapsule(index, CapsuleShape(a, b, desc.radius, settings.restitution, settings.friction), settings.filter, settings.density);
			}
		case .Polygon:
			{
				Vector2D[PolygonShape.MaxVertices] pts = default;
				for (int i = 0; i < desc.vertexCount; i++)
				{
					Vector2D v = desc.vertices[i];
					pts[i] = centre + .(v.x * c - v.y * s, v.x * s + v.y * c);
				}
				PolygonShape poly;
				if (PolygonShape.TryCreate(Span<Vector2D>(&pts[0], desc.vertexCount), out poly, settings.restitution, settings.friction))
					shapeId = shapes.AddPolygon(index, poly, settings.filter, settings.density);
			}
		default:
		}

		if (!shapeId.IsValid)
			return ShapeId.Invalid;

		int metaIndex;
		if (shapes.TryGetMeta(shapeId, out metaIndex))
			shapes.metas[metaIndex].localRotation = localAngle;
		AfterShapesChanged(index);
		return shapeId;
	}

	public ShapeId GetColliderShape(BodyId id, int colliderIndex)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return ShapeId.Invalid;
		return shapes.FindCollider(index, colliderIndex);
	}

	public bool RemoveShape(ShapeId shapeId)
	{
		int metaIndex;
		if (!shapes.TryGetMeta(shapeId, out metaIndex))
			return false;

		int bodyIndex = shapes.metas[metaIndex].bodyIndex;
		if (bodyIndex < 0 || bodyIndex >= active.Count || !active[bodyIndex])
			return false;

		if (!shapes.RemoveShape(shapeId))
			return false;

		AfterShapesChanged(bodyIndex);
		return true;
	}

	public bool RemoveShape(BodyId bodyId, ShapeId shapeId)
	{
		int bodyIndex;
		if (!TryGetIndex(bodyId, out bodyIndex))
			return false;

		int metaIndex;
		if (!shapes.TryGetMeta(shapeId, out metaIndex))
			return false;
		if (shapes.metas[metaIndex].bodyIndex != bodyIndex)
			return false;

		return RemoveShape(shapeId);
	}

	public bool IsShapeValid(ShapeId shapeId)
	{
		return shapes.IsShapeValid(shapeId);
	}

	// Sensor shapes generate overlap events but are skipped by the solver.
	public bool SetShapeSensor(ShapeId shapeId, bool isSensor) => ApplyShapeSetting(shapeId, .Sensor, 0.0f, default, isSensor, .Average);
	public bool SetShapeFriction(ShapeId shapeId, float value) => ApplyShapeSetting(shapeId, .Friction, value, default, false, .Average);
	public bool SetShapeRestitution(ShapeId shapeId, float value) => ApplyShapeSetting(shapeId, .Restitution, value, default, false, .Average);
	public bool SetShapeCollisionFilter(ShapeId shapeId, CollisionFilter filter) => ApplyShapeSetting(shapeId, .Filter, 0.0f, filter, false, .Average);
	public bool SetShapeFrictionCombine(ShapeId shapeId, CombineRule rule) => ApplyShapeSetting(shapeId, .FrictionCombine, 0.0f, default, false, rule);
	public bool SetShapeRestitutionCombine(ShapeId shapeId, CombineRule rule) => ApplyShapeSetting(shapeId, .RestitutionCombine, 0.0f, default, false, rule);

	// Per-body variants set every collider of the body. All-or-nothing on validity
	// (the value is checked on the first collider); a body with no colliders or a
	// stale id returns false.
	public bool SetBodyFriction(BodyId id, float value) => ApplyBodySetting(id, .Friction, value, default, false, .Average);
	public bool SetBodyRestitution(BodyId id, float value) => ApplyBodySetting(id, .Restitution, value, default, false, .Average);
	public bool SetBodyCollisionFilter(BodyId id, CollisionFilter filter) => ApplyBodySetting(id, .Filter, 0.0f, filter, false, .Average);
	public bool SetBodySensor(BodyId id, bool isSensor) => ApplyBodySetting(id, .Sensor, 0.0f, default, isSensor, .Average);
	public bool SetBodyFrictionCombine(BodyId id, CombineRule rule) => ApplyBodySetting(id, .FrictionCombine, 0.0f, default, false, rule);
	public bool SetBodyRestitutionCombine(BodyId id, CombineRule rule) => ApplyBodySetting(id, .RestitutionCombine, 0.0f, default, false, rule);

	private enum ShapeProp { Friction, Restitution, Filter, Sensor, FrictionCombine, RestitutionCombine }

	// Pairs are rebuilt from storage every step, so a changed value only needs
	// the owner awake; a same-value call touches nothing (sleep state, timers).
	private bool ApplyShapeSetting(ShapeId shapeId, ShapeProp prop, float f, CollisionFilter filter, bool flag, CombineRule rule)
	{
		int metaIndex;
		if (!shapes.TryGetMeta(shapeId, out metaIndex))
			return false;
		int bodyIndex = shapes.metas[metaIndex].bodyIndex;

		bool changed;
		bool ok;
		switch (prop)
		{
		case .Friction: ok = shapes.SetFriction(shapeId, f, out changed);
		case .Restitution: ok = shapes.SetRestitution(shapeId, f, out changed);
		case .Filter: ok = shapes.SetFilter(shapeId, filter, out changed);
		case .Sensor: ok = shapes.SetSensor(shapeId, flag, out changed);
		case .FrictionCombine: ok = shapes.SetFrictionCombine(shapeId, rule, out changed);
		case .RestitutionCombine: ok = shapes.SetRestitutionCombine(shapeId, rule, out changed);
		}
		if (ok && changed && bodyIndex >= 0 && bodyIndex < active.Count && active[bodyIndex])
			WakeBody(bodyIndex);
		return ok;
	}

	private bool ApplyBodySetting(BodyId id, ShapeProp prop, float f, CollisionFilter filter, bool flag, CombineRule rule)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return false;

		bool any = false;
		for (int shapeIndex = shapes.GetFirstShapeIndex(index); shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
		{
			ShapeId shapeId = .((uint32)shapeIndex, shapes.metas[shapeIndex].generation);
			if (!ApplyShapeSetting(shapeId, prop, f, filter, flag, rule))
				return false;
			any = true;
		}
		return any;
	}

	public CombineRule GetFrictionCombine(int index)
	{
		int shapeIndex = shapes.GetFirstShapeIndex(index);
		return shapeIndex >= 0 ? shapes.metas[shapeIndex].frictionCombine : .Average;
	}

	public CombineRule GetRestitutionCombine(int index)
	{
		int shapeIndex = shapes.GetFirstShapeIndex(index);
		return shapeIndex >= 0 ? shapes.metas[shapeIndex].restitutionCombine : .Average;
	}

	public bool IsShapeSensor(ShapeId shapeId)
	{
		return shapes.IsSensor(shapeId);
	}

	public bool IsBodySensor(int index)
	{
		return shapes.IsFirstShapeSensor(index);
	}

	public int GetShapeCount(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return 0;
		return shapes.GetShapeCount(index);
	}

	public int GetPrimaryShapeIndex(int index)
	{
		return shapes.GetFirstShapeIndex(index);
	}

	public bool TryGetPrimaryCircle(int index, out CircleShape shape)
	{
		return shapes.TryGetCircleAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public bool TryGetPrimaryBox(int index, out BoxShape shape)
	{
		return shapes.TryGetBoxAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public bool TryGetPrimaryCapsule(int index, out CapsuleShape shape)
	{
		return shapes.TryGetCapsuleAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public bool TryGetPrimaryPolygon(int index, out PolygonShape shape)
	{
		return shapes.TryGetPolygonAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public bool TryGetPrimarySegment(int index, out SegmentShape shape)
	{
		return shapes.TryGetSegmentAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public bool TryGetPrimaryChain(int index, out ChainShape shape)
	{
		return shapes.TryGetChainAt(shapes.GetFirstShapeIndex(index), out shape);
	}

	public void SetRotation(BodyId id, float rotation)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		rotations[index] = rotation;
		prevRotations[index] = rotation;
		teleported[index] = true;
		frontBuffer[index] = .(positions[index], rotation);
		backBuffer[index] = .(positions[index], rotation);
		TouchStatic(index);
		ResetSleepTimer(index);
	}

	public void SetPosition(BodyId id, Vector2D position)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		positions[index] = position;
		prevPositions[index] = position;
		teleported[index] = true;
		frontBuffer[index] = .(position, rotations[index]);
		backBuffer[index] = .(position, rotations[index]);
		TouchStatic(index);
		ResetSleepTimer(index);
	}

	public void SetVelocity(BodyId id, Vector2D velocity)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		velocities[index] = velocity;
		ResetSleepTimer(index);
	}

	public void SetAngularVelocity(BodyId id, float angularVelocity)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		angularVelocities[index] = angularVelocity;
		ResetSleepTimer(index);
	}

	// Explicit mass assignment. This also leaves Density mode, so later shape
	// edits keep the chosen mass instead of recomputing it from area * density.
	public void SetMass(BodyId id, float mass)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		masses[index] = mass;
		massModes[index] = .Explicit;
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	// Explicit mass, centre of mass (body-local) and inertia (about the body
	// origin). All three stay authoritative until SetMassFromDensity.
	public void SetMassProperties(BodyId id, float mass, Vector2D centreOfMass, float inertia)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		masses[index] = mass;
		massModes[index] = .Explicit;
		centersOfMass[index] = centreOfMass;
		inertias[index] = inertia;
		extras[index].massOverrides = 3;
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	public void SetCentreOfMass(BodyId id, Vector2D centreOfMass)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		centersOfMass[index] = centreOfMass;
		extras[index].massOverrides |= 1;
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	// Extra mass added on top of the shape/explicit mass (a point mass at the
	// centre of mass); it never changes the base mass property.
	public void SetAdditionalMass(BodyId id, float additionalMass)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		extras[index].additionalMass = Math.Max(0.0f, additionalMass);
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	public void SetSpeedLimits(BodyId id, float maxLinearSpeed, float maxAngularSpeed)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		extras[index].maxLinearSpeed = Math.Max(0.0f, maxLinearSpeed);
		extras[index].maxAngularSpeed = Math.Max(0.0f, maxAngularSpeed);
		ResetSleepTimer(index);
	}

	// Same value = no-op. Disallowing sleep wakes a sleeping body (it can never rest again).
	public void SetAllowSleep(BodyId id, bool allowSleep)
	{
		int index;
		if (!TryGetIndex(id, out index) || extras[index].disallowSleep == !allowSleep)
			return;

		extras[index].disallowSleep = !allowSleep;
		if (!allowSleep)
			WakeBody(index);
	}

	// Invalid (negative/NaN) values are ignored per field; 0 restores the default. Never wakes.
	public void SetSleepThresholds(BodyId id, float linearSpeed, float angularSpeed, float timeToSleep)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		if (linearSpeed >= 0.0f)
			extras[index].sleepLinearSpeed = linearSpeed;
		if (angularSpeed >= 0.0f)
			extras[index].sleepAngularSpeed = angularSpeed;
		if (timeToSleep >= 0.0f)
			extras[index].sleepTime = timeToSleep;
	}

	public void SetPositionLocks(BodyId id, bool lockX, bool lockY)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		BodyFlags value = (BodyFlags)((uint8)flags[index] & ~(uint8)(BodyFlags.LockX | BodyFlags.LockY));
		if (lockX)
			value = value | .LockX;
		if (lockY)
			value = value | .LockY;
		flags[index] = value;
		ResetSleepTimer(index);
	}

	public bool TryGetExtras(BodyId id, out BodyExtras value)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			value = .();
			return false;
		}
		value = extras[index];
		return true;
	}

	// CCD and render intervals use the origin for prescribed poses.
	public Vector2D MotionLocalPivot(int index)
	{
		return (motions[index] == .Dynamic && !flags[index].HasFlag(.IsStatic) && !hasTargets[index])
			? centersOfMass[index] : .Zero;
	}

	// Frame convention: positions are the body origin, velocities the linear velocity
	// of the centre of mass. Dynamic bodies turn about the centre of mass; static and
	// kinematic ones about the origin. This is the world vector from origin to pivot.
	[Inline]
	public Vector2D ComOffset(int index)
	{
		Vector2D local = centersOfMass[index];
		if ((local.x == 0.0f && local.y == 0.0f) || motions[index] != .Dynamic || flags[index].HasFlag(.IsStatic))
			return .Zero;
		return local.Rotate(rotations[index]);
	}

	[Inline]
	public Vector2D Com(int index) => positions[index] + ComOffset(index);

	// Every rotation made by the simulation goes through here, so the origin orbits the pivot.
	[Inline]
	public void RotateAboutCom(int index, float rotation)
	{
		Vector2D before = ComOffset(index);
		rotations[index] = rotation;
		if (before.x != 0.0f || before.y != 0.0f)
			positions[index] += before - ComOffset(index);
	}

	// Velocity of the body point at a world position.
	public bool TryGetVelocityAtPoint(BodyId id, Vector2D worldPoint, out Vector2D velocity)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			velocity = .Zero;
			return false;
		}
		velocity = velocities[index] + Vector2D.Cross(angularVelocities[index], worldPoint - Com(index));
		return true;
	}

	// Caps a velocity pair; called from both integration passes (no allocation).
	public static void ClampSpeeds(BodyExtras limits, ref Vector2D velocity, ref float angularVelocity)
	{
		if (limits.maxLinearSpeed > 0.0f && velocity.LengthSquared > limits.maxLinearSpeed * limits.maxLinearSpeed)
			velocity = velocity * (limits.maxLinearSpeed / Math.Sqrt(velocity.LengthSquared));
		if (limits.maxAngularSpeed > 0.0f)
			angularVelocity = Math.Clamp(angularVelocity, -limits.maxAngularSpeed, limits.maxAngularSpeed);
	}

	// Switches the body to Density mode and recomputes its mass, centroid and
	// inertia from the attached shapes' area * density.
	public void SetMassFromDensity(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		massModes[index] = .Density;
		extras[index].massOverrides = 0;
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	public bool TryGetMassMode(BodyId id, out MassMode mode)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			mode = .Explicit;
			return false;
		}
		mode = massModes[index];
		return true;
	}

	// Per-shape density changes the body's mass properties in both modes: it
	// re-weights an explicit mass, and re-derives a Density-mode mass.
	public bool SetShapeDensity(ShapeId shapeId, float density)
	{
		int metaIndex;
		if (!shapes.TryGetMeta(shapeId, out metaIndex))
			return false;

		int bodyIndex = shapes.metas[metaIndex].bodyIndex;
		if (bodyIndex < 0 || bodyIndex >= active.Count || !active[bodyIndex])
			return false;

		if (!shapes.SetDensity(shapeId, density))
			return false;

		RecalculateMassData(bodyIndex);
		ResetSleepTimer(bodyIndex);
		return true;
	}

	public bool TryGetShapeDensity(ShapeId shapeId, out float density)
	{
		return shapes.TryGetDensity(shapeId, out density);
	}

	public void SetGravityScale(BodyId id, float gravityScale)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		gravityScales[index] = gravityScale;
		ResetSleepTimer(index);
	}

	public void SetLinearDamping(BodyId id, float damping)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		linearDampings[index] = Math.Max(0.0f, damping);
		ResetSleepTimer(index);
	}

	public void SetAngularDamping(BodyId id, float damping)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		angularDampings[index] = Math.Max(0.0f, damping);
		ResetSleepTimer(index);
	}

	public bool TryGetLinearDamping(BodyId id, out float damping)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			damping = 0.0f;
			return false;
		}

		damping = linearDampings[index];
		return true;
	}

	public bool TryGetAngularDamping(BodyId id, out float damping)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			damping = 0.0f;
			return false;
		}

		damping = angularDampings[index];
		return true;
	}

	// Force/torque accumulators are consumed and cleared by the next Step().
	public void ApplyForce(BodyId id, Vector2D force)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		forces[index] += force;
		ResetSleepTimer(index);
	}

	public void ApplyTorque(BodyId id, float torque)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		torques[index] += torque;
		ResetSleepTimer(index);
	}

	public void ApplyForceAtPoint(BodyId id, Vector2D force, Vector2D worldPoint)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		Vector2D lever = worldPoint - Com(index);
		forces[index] += force;
		torques[index] += Vector2D.Cross(lever, force);
		ResetSleepTimer(index);
	}

	public void ClearForces(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		forces[index] = .Zero;
		torques[index] = 0.0f;
	}

	// Instant velocity changes, applied through invMass/invInertia so the
	// resulting state is independent of how the body's mass was configured.
	public void ApplyImpulse(BodyId id, Vector2D impulse)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		velocities[index] += impulse * invMasses[index];
		ResetSleepTimer(index);
	}

	// Same lever convention as ApplyForceAtPoint: about the centre of mass.
	public void ApplyImpulseAtPoint(BodyId id, Vector2D impulse, Vector2D worldPoint)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		ResetSleepTimer(index);
		velocities[index] += impulse * invMasses[index];
		angularVelocities[index] += Vector2D.Cross(worldPoint - Com(index), impulse) * invInertias[index];
	}

	public void ApplyAngularImpulse(BodyId id, float angularImpulse)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		angularVelocities[index] += angularImpulse * invInertias[index];
		ResetSleepTimer(index);
	}

	// Waking clears the sleeping flag and the rest timer. Every external mutation
	// that can change a body's motion routes through ResetSleepTimer, which is
	// what makes commands wake sleeping bodies.
	public void WakeBody(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;
		WakeBody(index);
	}

	public void WakeBody(int index)
	{
		if (index < 0 || index >= generations.Count)
			return;

		if (flags[index].HasFlag(.IsSleeping))
		{
			flags[index] = (BodyFlags)((uint8)flags[index] & ~(uint8)BodyFlags.IsSleeping);

			// Freezing kept the body on its last position; make the interpolation
			// pair match so waking never produces a visible snap.
			prevPositions[index] = positions[index];
			prevRotations[index] = rotations[index];
		}

		sleepTimers[index] = 0.0f;
	}

	// Puts a dynamic body to sleep: the body keeps its transform but stops
	// integrating, and its velocity/force accumulators are cleared so waking is
	// always a cold start.
	public void SleepBody(int index)
	{
		if (index < 0 || index >= generations.Count || !active[index])
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic)
			return;

		flags[index] = (BodyFlags)((uint8)flags[index] | (uint8)BodyFlags.IsSleeping);
		velocities[index] = .Zero;
		angularVelocities[index] = 0.0f;
		forces[index] = .Zero;
		torques[index] = 0.0f;
		prevPositions[index] = positions[index];
		prevRotations[index] = rotations[index];
	}

	// A sleeping body is frozen, so contacts treat it as immovable: an awake
	// neighbour must not sink into it or leak impulse into its stored velocity.
	[Inline]
	public float SolverInvMass(int index)
	{
		return flags[index].HasFlag(.IsSleeping) ? 0.0f : invMasses[index];
	}

	[Inline]
	public float SolverInvInertia(int index)
	{
		return flags[index].HasFlag(.IsSleeping) ? 0.0f : invInertias[index];
	}

	public bool IsSleeping(int index)
	{
		return index >= 0 && index < flags.Count
			&& active[index]
			&& flags[index].HasFlag(.IsSleeping);
	}

	public bool IsSleeping(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return false;
		return flags[index].HasFlag(.IsSleeping);
	}

	public bool TryGetSleepTimer(BodyId id, out float seconds)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			seconds = 0.0f;
			return false;
		}

		seconds = sleepTimers[index];
		return true;
	}

	// Accumulates rest time for one body. Island-level sleep in
	// PhysicsWorld.SleepIslands() is the only place that calls SleepBody, so an
	// entire contact island transitions at the same tick instead of one body
	// sleeping early and being re-woken by its still-awake neighbours.
	// Evaluated after the solver so the final velocity of the tick decides, not
	// the pre-collision integrated velocity.
	public void UpdateSleepTimer(int index, float deltaTime,
		float defaultLinear = PhysicsSettings.LinearSleepTolerance, float defaultAngular = PhysicsSettings.AngularSleepTolerance)
	{
		if (index < 0 || index >= generations.Count || !active[index])
			return;
		if (flags[index].HasFlag(.IsStatic) || motions[index] == .Kinematic || flags[index].HasFlag(.IsSleeping))
			return;

		BodyExtras extra = extras[index];
		float linearTolerance = extra.sleepLinearSpeed > 0.0f ? extra.sleepLinearSpeed : defaultLinear;
		float angularTolerance = extra.sleepAngularSpeed > 0.0f ? extra.sleepAngularSpeed : defaultAngular;
		bool isResting = velocities[index].LengthSquared <= linearTolerance * linearTolerance
			&& Math.Abs(angularVelocities[index]) <= angularTolerance;

		if (isResting)
		{
			sleepTimers[index] += deltaTime;
			return;
		}

		// Bleed the timer instead of erasing it: a single noisy contact tick no
		// longer throws away all the accumulated rest, while sustained motion still
		// drains it to zero. This lets a body that is visibly still but stuck in a
		// low-amplitude contact churn settle instead of resetting forever.
		float timer = sleepTimers[index] - deltaTime * PhysicsSettings.SleepTimerDecay;
		sleepTimers[index] = timer > 0.0f ? timer : 0.0f;
	}

	public void ResetSleepTimer(int index)
	{
		WakeBody(index);
	}

	public void SetStatic(BodyId id, bool isStatic)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		ApplyMotion(index, isStatic ? .Static : .Dynamic);
	}

	// Tallow-style transition: same type is a no-op; otherwise velocity, angular
	// velocity, forces, torque and the target are cleared while pose, identity,
	// shapes and joints are kept. Dynamic recomputes mass/inertia.
	public bool SetMotion(BodyId id, BodyMotion motion)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return false;
		ApplyMotion(index, motion);
		return true;
	}

	public bool TryGetMotion(BodyId id, out BodyMotion motion)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			motion = .Static;
			return false;
		}
		motion = motions[index];
		return true;
	}

	// Only kinematic bodies accept a target; it is consumed each step until reached.
	// ticks > 1 spreads the motion evenly and lands on the last one.
	public bool SetKinematicTarget(BodyId id, Vector2D position, float rotation, int32 ticks = 1)
	{
		int index;
		if (!TryGetIndex(id, out index) || motions[index] != .Kinematic)
			return false;

		hasTargets[index] = true;
		targetPositions[index] = position;
		targetRotations[index] = rotation;
		extras[index].targetDelay = Math.Clamp(ticks, 1, 1 << 20) - 1;
		WakeBody(index);
		return true;
	}

	// Step motion: same target data on a dynamic body.
	public bool SetStepTarget(BodyId id, Vector2D position, float rotation)
	{
		int index;
		if (!TryGetIndex(id, out index) || motions[index] != .Dynamic)
			return false;

		hasTargets[index] = true;
		targetPositions[index] = position;
		targetRotations[index] = rotation;
		extras[index].targetDelay = 0;
		WakeBody(index);
		return true;
	}

	private void ApplyMotion(int index, BodyMotion motion)
	{
		if (motions[index] == motion)
			return;

		motions[index] = motion;
		SetFlags(index, motion == .Static, flags[index].HasFlag(.FreezeRotation));
		staticRevision++;
		velocities[index] = .Zero;
		angularVelocities[index] = 0.0f;
		forces[index] = .Zero;
		torques[index] = 0.0f;
		hasTargets[index] = false;
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	public void SetFreezeRotation(BodyId id, bool freezeRotation)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return;

		SetFlags(index, flags[index].HasFlag(.IsStatic), freezeRotation);
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	public bool IsValid(BodyId id)
	{
		int index;
		return TryGetIndex(id, out index);
	}

	public bool TryGetPosition(BodyId id, out Vector2D position)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			position = .Zero;
			return false;
		}

		position = positions[index];
		return true;
	}

	public bool TryGetRotation(BodyId id, out float rotation)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			rotation = 0.0f;
			return false;
		}

		rotation = rotations[index];
		return true;
	}

	public bool TryGetVelocity(BodyId id, out Vector2D velocity)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			velocity = .Zero;
			return false;
		}

		velocity = velocities[index];
		return true;
	}

	public bool TryGetAngularVelocity(BodyId id, out float angularVelocity)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			angularVelocity = 0.0f;
			return false;
		}

		angularVelocity = angularVelocities[index];
		return true;
	}

	public bool TryGetMass(BodyId id, out float mass)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			mass = 0.0f;
			return false;
		}

		mass = masses[index];
		return true;
	}

	public bool TryGetInertia(BodyId id, out float inertia)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			inertia = 0.0f;
			return false;
		}

		inertia = inertias[index];
		return true;
	}

	public bool TryGetCenterOfMass(BodyId id, out Vector2D centerOfMass)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			centerOfMass = .Zero;
			return false;
		}

		centerOfMass = centersOfMass[index];
		return true;
	}

	public bool TryGetGravityScale(BodyId id, out float gravityScale)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			gravityScale = 0.0f;
			return false;
		}

		gravityScale = gravityScales[index];
		return true;
	}

	public bool IsStatic(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return false;
		return flags[index].HasFlag(.IsStatic);
	}

	public bool IsRotationFrozen(BodyId id)
	{
		int index;
		if (!TryGetIndex(id, out index))
			return false;
		return flags[index].HasFlag(.FreezeRotation);
	}

	public bool TryGetIndex(BodyId id, out int index)
	{
		index = (int)id.index;
		if (!id.IsValid || index < 0 || index >= generations.Count)
			return false;
		if (!active[index] || generations[index] != id.generation)
			return false;
		return true;
	}

	public BodyId GetId(int index)
	{
		return .((uint32)index, generations[index]);
	}

	public bool TryGetRenderTransform(BodyId id, float alpha, out Vector2D outPos, out float outRotation)
	{
		int index;
		if (!TryGetIndex(id, out index))
		{
			outPos = .Zero;
			outRotation = 0.0f;
			return false;
		}

		BodyTransform previous = backBuffer[index];
		BodyTransform current = frontBuffer[index];
		// Endpoints are returned as stored: a + (b - a) * 1 need not equal b.
		if (alpha >= 1.0f)
		{
			outPos = current.position;
			outRotation = current.rotation;
		}
		else if (!(alpha > 0.0f) || (previous.position == current.position && previous.rotation == current.rotation))
		{
			outPos = previous.position;
			outRotation = previous.rotation;
		}
		else
		{
			outRotation = (float)((double)previous.rotation + ((double)current.rotation - previous.rotation) * alpha);
			Vector2D pivot = MotionLocalPivot(index);
			if (pivot == .Zero || previous.rotation == current.rotation)
				outPos = Vector2D.Lerp(previous.position, current.position, alpha);
			else
			{
				Vector2D previousCom = previous.position + pivot.Rotate(previous.rotation);
				Vector2D currentCom = current.position + pivot.Rotate(current.rotation);
				outPos = Vector2D.Lerp(previousCom, currentCom, alpha) - pivot.Rotate(outRotation);
			}
		}
		return true;
	}

	public float GetRestitution(int index)
	{
		int shapeIndex = shapes.GetFirstShapeIndex(index);
		if (shapeIndex >= 0)
			return shapes.metas[shapeIndex].restitution;
		return 0.5f;
	}

	public float GetFriction(int index)
	{
		int shapeIndex = shapes.GetFirstShapeIndex(index);
		if (shapeIndex >= 0)
			return shapes.metas[shapeIndex].friction;
		return 0.4f;
	}

	// The body-level getter reports the creation collider's filter.
	[Inline]
	public CollisionFilter GetCollisionFilter(int index)
	{
		int shapeIndex = shapes.GetFirstShapeIndex(index);
		if (shapeIndex >= 0)
			return shapes.metas[shapeIndex].filter.Normalized;
		return CollisionFilter.Default;
	}

	// A disabled or differently filtered creation collider must not hide other shapes.
	public bool MayCollide(int a, int b)
	{
		int firstB = shapes.GetFirstShapeIndex(b);
		for (int shapeA = shapes.GetFirstShapeIndex(a); shapeA >= 0; shapeA = shapes.GetNextShapeIndex(shapeA))
		{
			let filterA = shapes.metas[shapeA].filter.Normalized;
			for (int shapeB = firstB; shapeB >= 0; shapeB = shapes.GetNextShapeIndex(shapeB))
				if (filterA.ShouldCollide(shapes.metas[shapeB].filter.Normalized))
					return true;
		}
		return false;
	}

	// Union of every shape's world AABB. Circle offsets rotate with the body, so
	// rotated bodies report the true swept position of offset colliders.
	[Inline]
	public AABB ComputeAABB(int index)
	{
		Vector2D position = positions[index];
		AABB result = .(position, position);
		bool hasShape = false;

		for (int shapeIndex = shapes.GetFirstShapeIndex(index); shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
		{
			AABB shapeAABB;
			if (!shapes.TryComputeShapeAABB(shapeIndex, position, rotations[index], out shapeAABB))
				continue;

			result = hasShape ? result.Combined(shapeAABB) : shapeAABB;
			hasShape = true;
		}

		return result;
	}

	public void UpdateAABBs()
	{
		if (StaticAABBsStale)
		{
			for (int i = 0; i < generations.Count; i++)
			{
				if (active[i])
					bodyAABBs[i] = ComputeAABB(i);
			}
			MarkAABBsCurrent();
			return;
		}
		for (int i in MovingSlots)
			bodyAABBs[i] = ComputeAABB(i);
	}

	// Writes the current simulation state into the back buffer and swaps it to the
	// front, leaving front = current step and back = previous step for interpolation.
	// An unchanged static holds the same pose in both buffers and is skipped.
	public void PublishRenderState()
	{
		if (publishRevision != staticRevision)
		{
			for (int i = 0; i < generations.Count; i++)
			{
				if (!active[i])
					continue;
				PublishSlot(i);
				if (flags[i].HasFlag(.IsStatic))
					frontBuffer[i] = backBuffer[i];
			}
			publishRevision = staticRevision;
		}
		else
		{
			for (int i in MovingSlots)
				PublishSlot(i);
		}

		var previousFront = frontBuffer;
		frontBuffer = backBuffer;
		backBuffer = previousFront;
	}

	private void PublishSlot(int i)
	{
		backBuffer[i] = .(positions[i], rotations[i]);
		if (teleported[i])
		{
			// The swap makes this the previous pose, so both ends match.
			frontBuffer[i] = backBuffer[i];
			teleported[i] = false;
		}
	}

	private void SetFlags(int index, bool isStatic, bool freezeRotation)
	{
		BodyFlags value = (BodyFlags)((uint8)flags[index] & (uint8)(BodyFlags.LockX | BodyFlags.LockY | BodyFlags.Continuous));
		if (isStatic)
			value = value | BodyFlags.IsStatic;
		if (freezeRotation)
			value = value | BodyFlags.FreezeRotation;
		flags[index] = value;
	}

	// Compound mass properties. In Density mode the total mass is the sum of each
	// shape's area * density; in Explicit mode it is the mass passed to Create or
	// SetMass. Either way every shape receives a share proportional to
	// area * density, the body-local centroid is the mass-weighted average of the
	// shape centroids, and inertia is taken about the body origin with the
	// parallel axis theorem: I = sum(I_cm + m * |d|^2). invInertias uses the
	// central value, I - m * |com|^2.
	public void RecalculateMassData(int index)
	{
		bool isStatic = flags[index].HasFlag(.IsStatic);
		bool freezeRotation = flags[index].HasFlag(.FreezeRotation);
		bool densityMode = massModes[index] == .Density;

		int firstShapeIndex = shapes.GetFirstShapeIndex(index);
		float totalWeight = 0.0f;
		for (int shapeIndex = firstShapeIndex; shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
			totalWeight += shapes.GetShapeMassWeight(shapeIndex);

		float mass = densityMode ? totalWeight : masses[index];
		if (densityMode)
			masses[index] = mass;

		float inertia = 0.0f;
		Vector2D centerOfMass = .Zero;

		if (mass > 0.0f && totalWeight > 0.0f)
		{
			float weightedX = 0.0f;
			float weightedY = 0.0f;

			for (int shapeIndex = firstShapeIndex; shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
			{
				float shapeMass = mass * shapes.GetShapeMassWeight(shapeIndex) / totalWeight;
				Vector2D centroid = shapes.GetShapeCentroid(shapeIndex);

				weightedX += centroid.x * shapeMass;
				weightedY += centroid.y * shapeMass;
				inertia += shapes.GetShapeInertia(shapeIndex, shapeMass) + shapeMass * centroid.LengthSquared;
			}

			centerOfMass = .(weightedX / mass, weightedY / mass);
		}

		BodyExtras extra = extras[index];
		// A moved centre of mass keeps the shapes' central inertia.
		if ((extra.massOverrides & 3) == 1)
			inertia += mass * (centersOfMass[index].LengthSquared - centerOfMass.LengthSquared);
		if (extra.additionalMass > 0.0f)
		{
			// Point mass at the centre of mass, folded into the inertia about the origin.
			Vector2D pointAt = (extra.massOverrides & 1) != 0 ? centersOfMass[index] : centerOfMass;
			inertia += extra.additionalMass * pointAt.LengthSquared;
			mass += extra.additionalMass;
		}

		if ((extra.massOverrides & 2) == 0)
			inertias[index] = inertia;
		else
			inertia = inertias[index];
		if ((extra.massOverrides & 1) == 0)
			centersOfMass[index] = centerOfMass;

		if (isStatic || motions[index] == .Kinematic || mass <= 0.0f)
		{
			invMasses[index] = 0.0f;
			invInertias[index] = 0.0f;
			return;
		}

		invMasses[index] = 1.0f / mass;

		float central = inertia - mass * centersOfMass[index].LengthSquared;
		if (freezeRotation || central <= 0.00001f)
		{
			invInertias[index] = 0.0f;
			return;
		}

		invInertias[index] = 1.0f / central;
	}

	// Fill a preflighted child after all its shapes are linked. The child uses
	// the parent's origin so copied colliders keep their authored local frames.
	public void FinishFractureChild(int source, BodyId body, Vector2D velocity, float mass, float centralInertia)
	{
		int index = (int)body.index;
		float rotation = rotations[source];
		rotations[index] = rotation;
		prevRotations[index] = rotation;
		frontBuffer[index] = .(positions[index], rotation);
		backBuffer[index] = frontBuffer[index];
		linearDampings[index] = linearDampings[source];
		angularDampings[index] = angularDampings[source];
		flags[index] = flags[source] & ~BodyFlags.IsSleeping;
		BodyExtras extra = extras[source];
		extra.platform = .Invalid;
		extra.platformVelocity = .Zero;
		extras[index] = extra;
		AfterShapesChanged(index);
		velocities[index] = velocity;
		angularVelocities[index] = angularVelocities[source];
		forces[index] = forces[source] * (mass / masses[source]);
		float sourceCentral = inertias[source] - masses[source] * centersOfMass[source].LengthSquared;
		torques[index] = torques[source] * (centralInertia / sourceCentral);
	}

	private void AfterShapesChanged(int index)
	{
		colliderTypes[index] = shapes.GetFirstShapeType(index);
		TouchStatic(index);
		RecalculateMassData(index);
		ResetSleepTimer(index);
	}

	// Snapshot restore: resizes every per-body SoA list to the given slot count.
	// The caller overwrites the contents afterwards from the snapshot bytes.
	public void ResizeSlotCount(int slotCount)
	{
		int count = slotCount < 0 ? 0 : slotCount;
		staticRevision++;

		positions.Resize(count);
		prevPositions.Resize(count);
		velocities.Resize(count);
		rotations.Resize(count);
		prevRotations.Resize(count);
		angularVelocities.Resize(count);
		masses.Resize(count);
		invMasses.Resize(count);
		inertias.Resize(count);
		invInertias.Resize(count);
		centersOfMass.Resize(count);
		gravityScales.Resize(count);
		linearDampings.Resize(count);
		angularDampings.Resize(count);
		extras.Resize(count);
		forces.Resize(count);
		torques.Resize(count);
		sleepTimers.Resize(count);
		bodyAABBs.Resize(count);
		flags.Resize(count);
		massModes.Resize(count);
		motions.Resize(count);
		hasTargets.Resize(count);
		targetPositions.Resize(count);
		targetRotations.Resize(count);
		colliderTypes.Resize(count);
		generations.Resize(count);
		tokens.Resize(count);
		active.Resize(count);
		firstJointIndices.Resize(count);
		frontBuffer.Resize(count);
		backBuffer.Resize(count);
		teleported.Resize(count);
		shapes.EnsureBodyCapacity(count);
	}

	private int AllocateSlot(uint32 reservedToken)
	{
		int index;
		if (freeSlots.Count > 0)
			index = freeSlots.PopBack();
		else
			index = generations.Count;

		EnsureSlot(index);
		generations[index]++;
		if (generations[index] == 0)
			generations[index] = 1;
		tokens[index] = reservedToken != 0 ? reservedToken : TokenSource.Next();
		return index;
	}

	private void EnsureSlot(int index)
	{
		while (positions.Count <= index)
		{
			positions.Add(.Zero);
			prevPositions.Add(.Zero);
			velocities.Add(.Zero);
			rotations.Add(0.0f);
			prevRotations.Add(0.0f);
			angularVelocities.Add(0.0f);
			masses.Add(1.0f);
			invMasses.Add(1.0f);
			inertias.Add(0.0f);
			invInertias.Add(0.0f);
			centersOfMass.Add(.Zero);
			gravityScales.Add(1.0f);
			linearDampings.Add(0.0f);
			angularDampings.Add(0.0f);
			extras.Add(.());
			forces.Add(.Zero);
			torques.Add(0.0f);
			sleepTimers.Add(0.0f);
			bodyAABBs.Add(.(.Zero, .Zero));
			flags.Add(.None);
			massModes.Add(.Explicit);
			motions.Add(.Dynamic);
			hasTargets.Add(false);
			targetPositions.Add(.Zero);
			targetRotations.Add(0.0f);
			colliderTypes.Add(.None);
			generations.Add(0);
			tokens.Add(0);
			active.Add(false);
			firstJointIndices.Add(-1);
			frontBuffer.Add(BodyTransform(.Zero, 0.0f));
			backBuffer.Add(BodyTransform(.Zero, 0.0f));
			teleported.Add(false);
		}

		shapes.EnsureBodyCapacity(index + 1);
	}
}

using System;
using Stampede2D.Bodies;
using Stampede2D.Colliders;

namespace Stampede2D.Deformables;

public struct SoftBoundaryContact
{
	public uint64 particleToken;
	public uint32 shapeToken;
	// Sum of the impulses on the particle over the completed tick.
	public Vector2D impulse;
}

// An opt-in stage for one authored particle pool. The world, constraints and
// particle pool must outlive this object. Drive coupled ticks with Step().
public class SoftRigidCoupling
{
	public const int MaxBoundaries = 128;
	public const int MaxContacts = 1024;

	private struct Registration
	{
		public uint32 token;
		public ShapeId id;
	}

	private struct Boundary
	{
		public int motionIndex;
		public float friction;
		public ConvexProxy shape;
		public Vector2D min;
		public Vector2D max;

		public bool Overlaps(Vector2D start, Vector2D end, float radius)
			=> Math.Max(start.x, end.x) >= min.x - radius && Math.Min(start.x, end.x) <= max.x + radius
			&& Math.Max(start.y, end.y) >= min.y - radius && Math.Min(start.y, end.y) <= max.y + radius;
	}

	private struct ContactSum
	{
		public Vector2D impulse;
		public bool touched;
	}

	private readonly PhysicsWorld world;
	private readonly SoftConstraints constraints;
	private readonly ParticleStorage pool;
	private readonly CollisionFilter filter;
	private readonly float friction;
	private Registration[] registrations ~ delete _;
	private Boundary[] boundaries ~ delete _;
	private ParticleBoundaryMotion[] motions ~ delete _;
	private ContactSum[] tickSums ~ delete _;
	private ContactSum[] substepSums ~ delete _;
	private Vector2D[] projectionNormals ~ delete _;
	private SoftBoundaryContact[] contacts ~ delete _;
	private int boundaryCount;
	private int motionCount;
	private int contactCount;
	private int omittedCount;

	private this(PhysicsWorld world, SoftConstraints constraints, int boundaryCapacity, int contactCapacity,
		CollisionFilter filter, float friction)
	{
		this.world = world;
		this.constraints = constraints;
		this.pool = constraints.[Friend]pool;
		this.filter = filter.Normalized;
		this.friction = friction;
		registrations = new Registration[boundaryCapacity];
		boundaries = new Boundary[boundaryCapacity];
		motions = new ParticleBoundaryMotion[boundaryCapacity];
		int pairs = pool.[Friend]positions.Count * boundaryCapacity;
		tickSums = new ContactSum[pairs];
		substepSums = new ContactSum[pairs];
		int projectionCapacity = boundaryCapacity > 0 ? pool.GetStats().reservedCapacity : 0;
		projectionNormals = new Vector2D[projectionCapacity];
		contacts = new SoftBoundaryContact[contactCapacity];
	}

	public static ParticleResult Create(PhysicsWorld world, SoftConstraints constraints, int boundaryCapacity,
		int contactCapacity, out SoftRigidCoupling coupling, CollisionFilter filter = default, float friction = 0)
	{
		coupling = null;
		if (world == null || constraints == null || boundaryCapacity < 0 || contactCapacity < 0
			|| !ParticleStorage.[Friend]Finite(.(friction, 0)) || friction < 0)
			return .InvalidInput;
		if (boundaryCapacity > MaxBoundaries || contactCapacity > MaxContacts)
			return .CapacityExceeded;
		coupling = new .(world, constraints, boundaryCapacity, contactCapacity, filter, friction);
		return .Success;
	}

	public int ReservedBytes => registrations.Count * (strideof(Registration) + strideof(Boundary) + strideof(ParticleBoundaryMotion))
		+ (tickSums.Count + substepSums.Count) * strideof(ContactSum) + contacts.Count * strideof(SoftBoundaryContact)
		+ projectionNormals.Count * strideof(Vector2D);

	public int ContactCount
	{
		get
		{
			using (world.[Friend]syncMonitor.Enter())
				return contactCount;
		}
	}

	public int OmittedContactCount
	{
		get
		{
			using (world.[Friend]syncMonitor.Enter())
				return omittedCount;
		}
	}

	public bool TryGetContact(int ordinal, out SoftBoundaryContact contact)
	{
		contact = default;
		using (world.[Friend]syncMonitor.Enter())
		{
			if (ordinal < 0 || ordinal >= contactCount)
				return false;
			contact = contacts[ordinal];
			return true;
		}
	}

	private bool HasBoundary(uint32 token)
	{
		for (int i = 0; i < boundaryCount && registrations[i].token <= token; i++)
			if (registrations[i].token == token)
				return true;
		return false;
	}

	// Tokens are unique across worlds. Validate the live shape at registration
	// and revalidate its generation and token when sampling the final rigid pose.
	public ParticleResult RegisterBoundary(uint32 shapeToken)
	{
		using (world.[Friend]syncMonitor.Enter())
		{
			if (!world.TryGetColliderId(shapeToken, let id))
				return .InvalidHandle;
			ShapeStorage shapes = world.[Friend]shapes;
			ref ShapeMeta meta = ref shapes.metas[(int)id.index];
			if (meta.type != .Box && meta.type != .Circle && meta.type != .Capsule
				&& (meta.type != .Polygon || shapes.polygons[meta.poolIndex].radius != 0))
				return .InvalidInput;

			int position = 0;
			while (position < boundaryCount && registrations[position].token < shapeToken)
				position++;
			if (position < boundaryCount && registrations[position].token == shapeToken)
				return .Success;
			if (boundaryCount == registrations.Count)
				return .CapacityExceeded;
			for (int i = boundaryCount; i > position; i--)
				registrations[i] = registrations[i - 1];
			registrations[position] = .{ token = shapeToken, id = id };
			boundaryCount++;
			return .Success;
		}
	}

	public bool UnregisterBoundary(uint32 shapeToken)
	{
		using (world.[Friend]syncMonitor.Enter())
		{
			for (int i = 0; i < boundaryCount; i++)
			{
				if (registrations[i].token != shapeToken)
					continue;
				boundaryCount--;
				for (int j = i; j < boundaryCount; j++)
					registrations[j] = registrations[j + 1];
				return true;
			}
			return false;
		}
	}

	public ParticleResult Step()
	{
		using (world.[Friend]syncMonitor.Enter())
		using (pool.[Friend]syncMonitor.Enter())
		{
			if (!constraints.[Friend]RowsAreLive())
				return .InvalidHandle;
			return world.[Friend]StepInternal(world.fixedDeltaTime, this);
		}
	}

	private void SampleBoundaries()
	{
		BodyStorage storage = world.[Friend]storage;
		ShapeStorage shapes = world.[Friend]shapes;
		motionCount = 0;
		for (int i = 0; i < boundaryCount; i++)
		{
			ref Boundary boundary = ref boundaries[i];
			boundary.motionIndex = -1;
			Registration registration = registrations[i];
			if (world.GetColliderToken(registration.id) != registration.token)
				continue;

			int shape = (int)registration.id.index;
			ref ShapeMeta meta = ref shapes.metas[shape];
			int body = meta.bodyIndex;
			BodyFlags flags = storage.flags[body];
			if (meta.isSensor || flags.HasFlag(.OutOfWorld) || !filter.ShouldCollide(meta.filter.Normalized))
				continue;

			int motion = 0;
			while (motion < motionCount && motions[motion].body != body)
				motion++;
			if (motion == motionCount)
			{
				bool dynamic = storage.motions[body] == .Dynamic;
				float inverseMass = dynamic ? storage.invMasses[body] : 0;
				motions[motion] = .{
					body = body, com = storage.Com(body),
					inverseMass = .(flags.HasFlag(.LockX) ? 0 : inverseMass, flags.HasFlag(.LockY) ? 0 : inverseMass),
					inverseInertia = dynamic && !flags.HasFlag(.FreezeRotation) ? storage.invInertias[body] : 0
				};
				motionCount++;
			}
			boundary.motionIndex = motion;
			boundary.friction = Math.Min(friction, meta.friction);
			world.[Friend]BuildShapeProxy(shape, 0, motions[motion].com, ref boundary.shape, let front);
			Vector2D low = boundary.shape.points[0];
			Vector2D high = low;
			for (int p = 1; p < boundary.shape.count; p++)
			{
				Vector2D point = boundary.shape.points[p];
				low = .(Math.Min(low.x, point.x), Math.Min(low.y, point.y));
				high = .(Math.Max(high.x, point.x), Math.Max(high.y, point.y));
			}
			Vector2D margin = .(boundary.shape.radius, boundary.shape.radius);
			boundary.min = low - margin;
			boundary.max = high + margin;
		}
	}

	// Step holds the world and particle monitors throughout the rigid and soft stages.
	private ParticleResult Solve(float delta, int substeps, Vector2D gravity, ClothSeams cloth = null, bool hasCloth = false,
		ClothSelfCollision selfCollision = null)
	{
		SampleBoundaries();
		for (int i = 0; i < tickSums.Count; i++)
			tickSums[i] = default;
		ParticleResult result = .Success;
		for (int step = 0; step < substeps; step++)
		{
			result = constraints.[Friend]Predict(delta, gravity, cloth, (hasCloth && motionCount > 0) ? this : null, selfCollision);
			if (result != .Success)
				break;
			if (motionCount > 0 && !SolveSubstep())
			{
				result = .InvalidInput;
				break;
			}
			cloth?.SampleReaction(constraints, delta);
			pool.[Friend]CommitPrediction();
		}
		PublishContacts();
		return result;
	}

	private bool HasDeepOverlap()
	{
		const float Slop = 0.01f;
		for (int slot in pool.[Friend]activeSlots)
		{
			float radius = pool.[Friend]radii[slot];
			if (pool.[Friend]inverseMasses[slot] == 0)
				continue;
			for (int i = 0; i < boundaryCount; i++)
			{
				ref Boundary boundary = ref boundaries[i];
				if (boundary.motionIndex < 0)
					continue;
				let point = pool.[Friend]positions[slot] - motions[boundary.motionIndex].com;
				if (boundary.Overlaps(point, point, radius)
					&& SoftBoundaryGeometry.[Friend]Distance(ref boundary.shape, point).distance < radius - Slop)
					return true;
			}
		}
		return false;
	}

	// Project positions inside the cloth solve so a rigid boundary's correction
	// spreads through adjacent triangles. The final sweep owns velocity exchange.
	private void ProjectBoundaries()
	{
		for (int slot in pool.[Friend]activeSlots)
		{
			projectionNormals[slot] = .Zero;
			if (pool.[Friend]inverseMasses[slot] == 0)
				continue;
			let position = pool.[Friend]positions[slot];
			let radius = pool.[Friend]radii[slot];
			ref Vector2D next = ref pool.[Friend]nextPositions[slot];
			for (int i = 0; i < boundaryCount; i++)
			{
				ref Boundary boundary = ref boundaries[i];
				if (boundary.motionIndex < 0)
					continue;
				let com = motions[boundary.motionIndex].com;
				let start = position - com;
				var end = next - com;
				let predicted = end;
				if (boundary.Overlaps(start, end, radius)
					&& SoftBoundaryGeometry.Clip(ref boundary.shape, start, ref end, radius, let contact))
				{
					next += end - predicted;
					if (Vector2D.Dot(end - contact.pointB, contact.normal) <= radius + 0.00001f)
						projectionNormals[slot] = contact.normal;
				}
			}
		}
	}

	private bool SolveSubstep()
	{
		BodyStorage storage = world.[Friend]storage;
		for (int i = 0; i < motionCount; i++)
		{
			ref ParticleBoundaryMotion motion = ref motions[i];
			motion.velocity = storage.velocities[motion.body];
			motion.spin = storage.angularVelocities[motion.body];
			motion.changed = false;
		}

		for (int slot in pool.[Friend]activeSlots)
		{
			float inverseMass = pool.[Friend]inverseMasses[slot];
			float radius = pool.[Friend]radii[slot];
			Vector2D position = pool.[Friend]positions[slot];
			ref Vector2D next = ref pool.[Friend]nextPositions[slot];
			ref Vector2D velocity = ref pool.[Friend]nextVelocities[slot];
			for (int i = 0; i < boundaryCount; i++)
			{
				ref ContactSum sum = ref substepSums[slot * registrations.Count + i];
				sum = default;
				ref Boundary boundary = ref boundaries[i];
				if (inverseMass == 0 || boundary.motionIndex < 0)
					continue;

				ref ParticleBoundaryMotion motion = ref motions[boundary.motionIndex];
				Vector2D start = position - motion.com;
				Vector2D end = next - motion.com;
				Vector2D predicted = end;
				if (!boundary.Overlaps(start, end, radius))
					continue;
				if (!SoftBoundaryGeometry.Clip(ref boundary.shape, start, ref end, radius, let contact))
					continue;

				next += end - predicted;
				sum = .{ touched = true, impulse = ParticleBoundaryImpulse.Exchange(ref motion, ref velocity, inverseMass,
					contact.pointB, contact.normal, boundary.friction) };
			}
		}

		if (!constraints.[Friend]PredictionIsFinite())
			return false;
		for (int i = 0; i < motionCount; i++)
		{
			ref ParticleBoundaryMotion motion = ref motions[i];
			if (!ParticleStorage.[Friend]Finite(motion.velocity) || !PhysicsWorld.[Friend]IsFinite(motion.spin))
				return false;
		}
		for (int slot in pool.[Friend]activeSlots)
		{
			for (int i = 0; i < boundaryCount; i++)
			{
				int key = slot * registrations.Count + i;
				ContactSum sum = substepSums[key];
				if (!ParticleStorage.[Friend]Finite(tickSums[key].impulse + sum.impulse))
					return false;
			}
		}

		for (int i = 0; i < motionCount; i++)
		{
			ref ParticleBoundaryMotion motion = ref motions[i];
			if (!motion.changed)
				continue;
			storage.WakeBody(motion.body);
			storage.velocities[motion.body] = motion.velocity;
			storage.angularVelocities[motion.body] = motion.spin;
		}
		for (int slot in pool.[Friend]activeSlots)
		{
			for (int i = 0; i < boundaryCount; i++)
			{
				int key = slot * registrations.Count + i;
				ContactSum sum = substepSums[key];
				tickSums[key].touched |= sum.touched;
				tickSums[key].impulse += sum.impulse;
			}
		}
		return true;
	}

	private void PublishContacts()
	{
		contactCount = 0;
		omittedCount = 0;
		// ParticleStorage appends slots in token order, even after slot reuse.
		for (int slot in pool.[Friend]activeSlots)
		{
			for (int i = 0; i < boundaryCount; i++)
			{
				ContactSum sum = tickSums[slot * registrations.Count + i];
				if (!sum.touched)
					continue;
				if (contactCount == contacts.Count)
				{
					omittedCount++;
					continue;
				}
				contacts[contactCount++] = .{
					particleToken = pool.[Friend]tokens[slot],
					shapeToken = registrations[i].token,
					impulse = sum.impulse
				};
			}
		}
	}
}

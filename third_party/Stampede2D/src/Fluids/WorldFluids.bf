using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Deformables;
using Stampede2D.Globals;
using Stampede2D.Serialization;

namespace Stampede2D.Fluids;

public struct FluidSettings
{
	public FluidParameters parameters;
	public CollisionFilter filter;
	public int particleCapacity;
	public int pairCapacity;
	public int boundaryCapacity;
	public int contactCapacity;
	public float friction;
}

public struct FluidContact
{
	public uint64 particleToken;
	public uint32 shapeToken;
	public Vector2D impulse; // Total impulse on the particle during the tick, N·s.
}

public struct FluidStatus
{
	public ParticleStorageStats particles;
	public FluidStepStats lastSubstep;
	public FluidStepResult result;
	public uint64 tick;
	public int completedSubsteps;
	public int boundaryCount;
	public int contactCount;
	public int omittedContacts;
	public int reservedBytes;
	public bool stepped;
}

class WorldFluids
{
	private struct Boundary
	{
		public uint32 token;
		public ShapeId shape;
		public int motion;
		public bool fixedWall;
		public Vector2D startCom;
		public Vector2D min;
		public Vector2D max;
		public ConvexProxy proxy;
	}

	private struct Contact
	{
		public Vector2D normal;
		public Vector2D impulse;
		public bool touched;
	}

	public readonly FluidSettings settings;
	public FluidStorage pool ~ delete _;
	public List<uint8> hashBuffer = new .() ~ delete _;
	public FluidStatus status;
	public int boundaryCount;
	private readonly PhysicsWorld world;
	private Boundary[] boundaries ~ delete _;
	private ParticleBoundaryMotion[] motions ~ delete _;
	private Contact[] pending ~ delete _;
	private Contact[] tickContacts ~ delete _;
	private FluidContact[] contacts ~ delete _;
	private int motionCount;
	private float startFraction;
	private float endFraction;

	private this(PhysicsWorld world, FluidStorage pool, FluidSettings settings)
	{
		this.world = world;
		this.pool = pool;
		this.settings = settings;
		boundaries = new Boundary[settings.boundaryCapacity];
		motions = new ParticleBoundaryMotion[settings.boundaryCapacity];
		pending = new Contact[settings.particleCapacity * settings.boundaryCapacity];
		tickContacts = new Contact[pending.Count];
		contacts = new FluidContact[settings.contactCapacity];
		hashBuffer.Reserve(FluidState.MaxBytes(settings));
	}

	public static ParticleResult Create(PhysicsWorld world, FluidSettings settings, out WorldFluids fluid)
	{
		fluid = null;
		if (settings.boundaryCapacity < 0 || settings.contactCapacity < 0
			|| !(settings.friction >= 0 && settings.friction <= 1))
			return .InvalidInput;
		if (settings.boundaryCapacity > SoftRigidCoupling.MaxBoundaries || settings.contactCapacity > SoftRigidCoupling.MaxContacts)
			return .CapacityExceeded;
		var normalized = settings;
		normalized.filter = settings.filter.Normalized;
		if (!settings.parameters.useBounds)
			normalized.parameters.bounds = default;
		let result = FluidStorage.CreatePool(settings.parameters, settings.particleCapacity, settings.pairCapacity, let pool);
		if (result == .Success)
			fluid = new .(world, pool, normalized);
		return result;
	}

	public bool FitsWith(WorldSoftBodies soft) => soft == null
		|| (settings.particleCapacity + soft.settings.particleCapacity <= ParticleStorage.MaxCapacity
			&& settings.boundaryCapacity + soft.settings.boundaryCapacity <= SoftRigidCoupling.MaxBoundaries
			&& settings.contactCapacity + soft.settings.contactCapacity + soft.settings.clothContactCapacity <= SoftRigidCoupling.MaxContacts
			&& ReservedBytes + soft.ReservedBytes <= (16 << 20));

	public int ReservedBytes => pool.ReservedBytes + hashBuffer.Capacity
		+ boundaries.Count * (strideof(Boundary) + strideof(ParticleBoundaryMotion))
		+ (pending.Count + tickContacts.Count) * strideof(Contact) + contacts.Count * strideof(FluidContact);

	public uint32 BoundaryToken(int index) => boundaries[index].token;

	public bool HasBoundary(uint32 token)
	{
		for (int i = 0; i < boundaryCount && boundaries[i].token <= token; i++)
			if (boundaries[i].token == token)
				return true;
		return false;
	}

	public ParticleResult Register(uint32 token)
	{
		if (!world.TryGetColliderId(token, let id))
			return .InvalidHandle;
		let shapes = world.[Friend]shapes;
		let meta = ref shapes.metas[(int)id.index];
		if (meta.type != .Box && meta.type != .Circle && meta.type != .Capsule
			&& (meta.type != .Polygon || shapes.polygons[meta.poolIndex].radius != 0))
			return .InvalidInput;

		int index = 0;
		while (index < boundaryCount && boundaries[index].token < token)
			index++;
		if (index < boundaryCount && boundaries[index].token == token)
			return .Success;
		if (boundaryCount == boundaries.Count)
			return .CapacityExceeded;
		for (int i = boundaryCount; i > index; i--)
			boundaries[i] = boundaries[i - 1];
		boundaries[index] = .{token = token, shape = id};
		boundaryCount++;
		return .Success;
	}

	public bool Unregister(uint32 token)
	{
		for (int i < boundaryCount)
		{
			if (boundaries[i].token != token)
				continue;
			RemoveBoundary(i);
			return true;
		}
		return false;
	}

	private void RemoveBoundary(int index)
	{
		boundaryCount--;
		for (int i = index; i < boundaryCount; i++)
			boundaries[i] = boundaries[i + 1];
	}

	public void Prune()
	{
		for (int i = boundaryCount - 1; i >= 0; i--)
			if (world.GetColliderToken(boundaries[i].shape) != boundaries[i].token)
				RemoveBoundary(i);
	}

	private bool Participates(ref ShapeMeta meta)
		=> !meta.isSensor && !world.[Friend]storage.flags[meta.bodyIndex].HasFlag(.OutOfWorld)
			&& settings.filter.ShouldCollide(meta.filter.Normalized);

	public bool ReplacesBuoyancy(int body)
	{
		if (pool.[Friend]particles.[Friend]activeSlots.Count == 0)
			return false;
		for (int i < boundaryCount)
		{
			ref ShapeMeta meta = ref world.[Friend]shapes.metas[(int)boundaries[i].shape.index];
			if (meta.bodyIndex == body && Participates(ref meta))
				return true;
		}
		return false;
	}

	public void CaptureStart()
	{
		let storage = world.[Friend]storage;
		let shapes = world.[Friend]shapes;
		for (int i < boundaryCount)
			boundaries[i].startCom = storage.Com(shapes.metas[(int)boundaries[i].shape.index].bodyIndex);
	}

	private void SampleBoundaries()
	{
		let storage = world.[Friend]storage;
		let shapes = world.[Friend]shapes;
		motionCount = 0;
		for (int i < boundaryCount)
		{
			ref Boundary boundary = ref boundaries[i];
			boundary.motion = -1;
			int shape = (int)boundary.shape.index;
			ref ShapeMeta meta = ref shapes.metas[shape];
			if (!Participates(ref meta))
				continue;
			int body = meta.bodyIndex;
			BodyFlags flags = storage.flags[body];
			int motion = 0;
			while (motion < motionCount && motions[motion].body != body)
				motion++;
			if (motion == motionCount)
			{
				bool dynamic = storage.motions[body] == .Dynamic;
				float mass = dynamic ? storage.invMasses[body] : 0;
				motions[motion] = .{
					body = body, com = storage.Com(body),
					inverseMass = .(flags.HasFlag(.LockX) ? 0 : mass, flags.HasFlag(.LockY) ? 0 : mass),
					inverseInertia = dynamic && !flags.HasFlag(.FreezeRotation) ? storage.invInertias[body] : 0
				};
				motionCount++;
			}
			boundary.motion = motion;
			boundary.fixedWall = storage.motions[body] == .Static;
			world.[Friend]BuildShapeProxy(shape, 0, motions[motion].com, ref boundary.proxy, ?);
			Vector2D low = boundary.proxy.points[0];
			Vector2D high = low;
			for (int p = 1; p < boundary.proxy.count; p++)
			{
				Vector2D point = boundary.proxy.points[p];
				low = .(Math.Min(low.x, point.x), Math.Min(low.y, point.y));
				high = .(Math.Max(high.x, point.x), Math.Max(high.y, point.y));
			}
			Vector2D margin = .(boundary.proxy.radius, boundary.proxy.radius);
			boundary.min = low - margin;
			boundary.max = high + margin;
		}
	}

	public void Reject()
	{
		status = .{result = .InvalidInput, tick = status.tick};
	}

	public void Solve(float delta, int substeps, Vector2D gravity, uint64 tick)
	{
		status = .{ stepped = true, tick = tick };
		let slots = pool.[Friend]particles.[Friend]activeSlots;
		if (slots.Count == 0)
		{
			status.completedSubsteps = substeps;
			return;
		}
		SampleBoundaries();
		int contactSlots = slots.Count * settings.boundaryCapacity;
		for (int key < contactSlots)
			tickContacts[key] = default;
		for (int i < substeps)
		{
			startFraction = (float)i / substeps;
			endFraction = (float)(i + 1) / substeps;
			for (int key < contactSlots)
				pending[key] = default;
			let storage = world.[Friend]storage;
			for (int j < motionCount)
			{
				ref ParticleBoundaryMotion motion = ref motions[j];
				motion.velocity = storage.velocities[motion.body];
				motion.spin = storage.angularVelocities[motion.body];
				motion.changed = false;
			}
			status.result = pool.[Friend]StepCoupled(delta, gravity, out status.lastSubstep, motionCount == 0 ? null : this);
			if (status.result != .Success)
				break;
			status.completedSubsteps++;
			Commit(slots.Count);
		}

		let particles = pool.[Friend]particles;
		for (int ordinal < slots.Count)
		{
			for (int i < boundaryCount)
			{
				let contact = tickContacts[ordinal * settings.boundaryCapacity + i];
				if (!contact.touched)
					continue;
				if (status.contactCount == contacts.Count)
					status.omittedContacts++;
				else
					contacts[status.contactCount++] = .{
						particleToken = particles.[Friend]tokens[slots[ordinal]],
						shapeToken = boundaries[i].token, impulse = contact.impulse
					};
			}
		}
	}

	public bool TryGetContact(int ordinal, out FluidContact contact)
	{
		contact = default;
		if (ordinal < 0 || ordinal >= status.contactCount)
			return false;
		contact = contacts[ordinal];
		return true;
	}

	// Translate the sampled convex silhouette along the actual rigid step.
	// Pressure corrections use the end of the current fluid substep.
	public Vector2D Project(int ordinal, Vector2D start, Vector2D candidate, bool prediction, ref Vector2D movingCorrection)
	{
		var end = candidate;
		let radius = settings.parameters.particleRadius;
		for (int i < boundaryCount)
		{
			ref Boundary boundary = ref boundaries[i];
			if (boundary.motion < 0)
				continue;
			let com = motions[boundary.motion].com;
			let endCom = Vector2D.Lerp(boundary.startCom, com, endFraction);
			let startCom = prediction ? Vector2D.Lerp(boundary.startCom, com, startFraction) : endCom;
			let localStart = start - startCom;
			var localEnd = end - endCom;
			if (Math.Max(localStart.x, localEnd.x) + radius < boundary.min.x
				|| Math.Min(localStart.x, localEnd.x) - radius > boundary.max.x
				|| Math.Max(localStart.y, localEnd.y) + radius < boundary.min.y
				|| Math.Min(localStart.y, localEnd.y) - radius > boundary.max.y)
				continue;

			let before = localEnd;
			if (!SoftBoundaryGeometry.Clip(ref boundary.proxy, localStart, ref localEnd, radius, let hit))
				continue;
			let correction = localEnd - before;
			end += correction;
			if (!boundary.fixedWall)
				movingCorrection += correction;
			ref Contact contact = ref pending[ordinal * settings.boundaryCapacity + i];
			contact.touched = true;
			contact.normal = hit.normal;
		}
		return end;
	}

	public bool Exchange(int ordinal, Vector2D position, ref Vector2D velocity)
	{
		for (int i < boundaryCount)
		{
			int key = ordinal * settings.boundaryCapacity + i;
			ref Contact contact = ref pending[key];
			if (!contact.touched)
				continue;
			ref Boundary boundary = ref boundaries[i];
			ref ParticleBoundaryMotion motion = ref motions[boundary.motion];
			let friction = Math.Min(settings.friction, world.[Friend]shapes.metas[(int)boundary.shape.index].friction);
			// The particle represents a point mass. Apply both impulses at its center.
			contact.impulse = ParticleBoundaryImpulse.Exchange(ref motion, ref velocity,
				1.0f / settings.parameters.particleMass, position - motion.com, contact.normal, friction);
			if (!ParticleStorage.[Friend]Finite(motion.velocity) || !PhysicsWorld.[Friend]IsFinite(motion.spin)
				|| !ParticleStorage.[Friend]Finite(tickContacts[key].impulse + contact.impulse))
				return false;
		}
		return true;
	}

	private void Commit(int count)
	{
		let storage = world.[Friend]storage;
		for (int i < motionCount)
		{
			ref ParticleBoundaryMotion motion = ref motions[i];
			if (!motion.changed)
				continue;
			storage.WakeBody(motion.body);
			storage.velocities[motion.body] = motion.velocity;
			storage.angularVelocities[motion.body] = motion.spin;
		}

		for (int ordinal < count)
		{
			for (int i < boundaryCount)
			{
				int key = ordinal * settings.boundaryCapacity + i;
				tickContacts[key].touched |= pending[key].touched;
				tickContacts[key].impulse += pending[key].impulse;
			}
		}
	}

	public void WriteDebug(ref DebugLineWriter writer)
	{
		let particles = pool.[Friend]particles;
		int limit = writer.count + 1024;
		for (int slot in particles.[Friend]activeSlots)
		{
			if (writer.count + 8 > limit)
				break;
			writer.Arc(particles.[Friend]positions[slot], settings.parameters.particleRadius, 0, 2 * PhysicsMath.Pi, 8);
		}
	}
}

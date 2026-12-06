using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Serialization;

namespace Stampede2D.Deformables;

public struct SoftBodySettings
{
	public int particleCapacity;
	public int constraintCapacity;
	public int boundaryCapacity;
	public int contactCapacity;
	public int seamCapacity;
	// Zero disables cloth vertex self-contact and its reservations.
	public int clothContactCapacity;
	public CollisionFilter filter;
	public float friction;

	public ParticleResult Validate()
	{
		if (particleCapacity < 0 || constraintCapacity < 0 || boundaryCapacity < 0 || contactCapacity < 0
			|| seamCapacity < 0 || clothContactCapacity < 0 || !(friction >= 0 && friction <= float.MaxValue))
			return .InvalidInput;
		if (particleCapacity > ParticleStorage.MaxCapacity || constraintCapacity > SoftConstraints.MaxRows
			|| boundaryCapacity > SoftRigidCoupling.MaxBoundaries || contactCapacity > SoftRigidCoupling.MaxContacts
			|| seamCapacity > ClothSeams.MaxSeams || clothContactCapacity > SoftRigidCoupling.MaxContacts - contactCapacity)
			return .CapacityExceeded;
		return .Success;
	}
}

public struct SoftBodyStatus
{
	public ParticleStorageStats particles;
	public int dynamicParticles;
	public int constraintCount;
	public int anchorCount;
	public int boundaryCount;
	public int contactCount;
	public int omittedContacts;
	public int clothContactCount;
	public bool clothContactsSaturated;
	public bool clothCandidateLimitReached;
	public int reservedBytes;
	public bool stepped;
	public ParticleResult lastResult;
}

class WorldSoftBodies
{
	private const int MaxDebugLines = 1024;

	public struct Anchor
	{
		public uint32 token;
		public BodyId body;
		public Vector2D local;
	}

	public SoftRigidCoupling coupling ~ delete _;
	public ClothSeams cloth ~ delete _;
	public ClothSelfCollision selfCollision ~ delete _;
	public SoftConstraints constraints ~ delete _;
	public ParticleStorage particles ~ delete _;
	public Anchor[] anchors ~ delete _;
	public Vector2D[] anchorPoints ~ delete _;
	public List<uint8> hashBuffer = new .() ~ delete _;
	public SoftBodySettings settings;
	public bool stepped;
	public bool hasCloth;
	public ParticleResult lastResult;

	public static ParticleResult Create(PhysicsWorld world, SoftBodySettings settings, out WorldSoftBodies system)
	{
		system = null;
		let validation = settings.Validate();
		if (validation != .Success)
			return validation;
		let result = ParticleStorage.CreatePool(settings.particleCapacity, let pool);
		if (result != .Success)
			return result;
		var settings;
		settings.filter = settings.filter.Normalized;
		system = new .();
		system.settings = settings;
		system.particles = pool;
		SoftConstraints.Create(pool, settings.constraintCapacity, out system.constraints);
		SoftRigidCoupling.Create(world, system.constraints, settings.boundaryCapacity, settings.contactCapacity,
			out system.coupling, settings.filter, settings.friction);
		system.anchors = new Anchor[settings.particleCapacity];
		system.anchorPoints = new Vector2D[settings.particleCapacity];
		if (settings.seamCapacity > 0)
			system.cloth = new .(settings.seamCapacity);
		if (settings.clothContactCapacity > 0)
			system.selfCollision = new .(pool, settings);
		system.hashBuffer.Reserve(SoftBodyState.MaxBytes(settings));
		return .Success;
	}

	public ParticleResult Remove(ParticleHandle handle)
	{
		if (particles.[Friend]IsLive(handle) && (cloth?.References(handle) ?? false))
			return .InvalidInput;
		let result = particles.Remove(handle);
		if (result != .Success)
			return result;
		anchors[handle.index] = default;
		if (selfCollision != null)
			selfCollision.meshTokens[handle.index] = 0;
		let rows = constraints.[Friend]rows;
		int kept = 0;
		for (int i = 0; i < constraints.[Friend]count; i++)
		{
			let row = rows[i];
			if (row.a.token != handle.token && row.b.token != handle.token && row.c.token != handle.token)
				rows[kept++] = row;
		}
		constraints.[Friend]count = kept;
		return .Success;
	}

	public void RejectStep()
	{
		stepped = false;
		lastResult = .InvalidInput;
	}

	public void PruneRigidReferences(PhysicsWorld world)
	{
		for (int slot in particles.[Friend]activeSlots)
		{
			ref Anchor anchor = ref anchors[slot];
			if (anchor.token != 0 && world.GetBodyToken(anchor.body) != anchor.token)
				anchor = default;
		}
		let registrations = coupling.[Friend]registrations;
		int kept = 0;
		for (int i = 0; i < coupling.[Friend]boundaryCount; i++)
			if (world.GetColliderToken(registrations[i].id) == registrations[i].token)
				registrations[kept++] = registrations[i];
		coupling.[Friend]boundaryCount = kept;
	}

	public ParticleResult Solve(PhysicsWorld world, float delta, int substeps, Vector2D gravity)
	{
		stepped = true;
		lastResult = .InvalidInput;
		coupling.[Friend]contactCount = 0;
		coupling.[Friend]omittedCount = 0;
		let bodies = world.[Friend]storage;
		for (int slot in particles.[Friend]activeSlots)
		{
			let anchor = anchors[slot];
			if (anchor.token == 0)
				continue;
			int body = (int)anchor.body.index;
			let point = bodies.positions[body] + anchor.local.Rotate(bodies.rotations[body]);
			if (!ParticleStorage.[Friend]FiniteBounds(point, particles.[Friend]radii[slot]))
				return lastResult;
			anchorPoints[slot] = point;
		}
		for (int slot in particles.[Friend]activeSlots)
			if (anchors[slot].token != 0)
				particles.[Friend]positions[slot] = anchorPoints[slot];
		cloth?.BeginTick(constraints);
		let collision = hasCloth ? selfCollision : null;
		collision?.BeginTick(constraints);
		lastResult = coupling.[Friend]Solve(delta, substeps, gravity, cloth, hasCloth, collision);
		if (lastResult == .Success)
			cloth?.EndTick();
		return lastResult;
	}

	public SoftBodyStatus ReadStatus()
	{
		SoftBodyStatus status = .();
		status.particles = particles.GetStats();
		for (int slot in particles.[Friend]activeSlots)
		{
			if (particles.[Friend]inverseMasses[slot] > 0)
				status.dynamicParticles++;
			if (anchors[slot].token != 0)
				status.anchorCount++;
		}
		status.constraintCount = constraints.[Friend]count;
		status.boundaryCount = coupling.[Friend]boundaryCount;
		status.contactCount = coupling.[Friend]contactCount;
		status.omittedContacts = coupling.[Friend]omittedCount;
		status.clothContactCount = selfCollision?.contacts.Count ?? 0;
		status.clothContactsSaturated = selfCollision?.saturated ?? false;
		status.clothCandidateLimitReached = selfCollision?.candidateLimitReached ?? false;
		status.reservedBytes = ReservedBytes;
		status.stepped = stepped;
		status.lastResult = lastResult;
		return status;
	}

	public int ReservedBytes => particles.GetStats().reservedBytes + constraints.ReservedBytes + coupling.ReservedBytes
		+ (cloth?.ReservedBytes ?? 0) + (selfCollision?.ReservedBytes ?? 0) + anchors.Count * (strideof(Anchor) + strideof(Vector2D)) + hashBuffer.Capacity;

	public void WriteDebug(ref DebugLineWriter writer)
	{
		int limit = writer.count + MaxDebugLines;
		if (selfCollision != null)
		{
			for (let contact in selfCollision.contacts)
			{
				if (writer.count == limit)
					return;
				writer.Add(contact.point, contact.point + contact.normal * Math.Min(contact.depth, 0.25f));
			}
		}
		let positions = particles.[Friend]positions;
		for (int slot in particles.[Friend]activeSlots)
		{
			if (writer.count + 8 > limit)
				break;
			writer.Arc(positions[slot], particles.[Friend]radii[slot], 0, 2 * PhysicsMath.Pi, 8);
		}
		for (int i = 0; i < constraints.[Friend]count && writer.count < limit; i++)
		{
			let row = constraints.[Friend]rows[i];
			let a = positions[row.a.index];
			let b = positions[row.b.index];
			writer.Add(a, b);
			if (row.kind == .Area && writer.count < limit)
			{
				let c = positions[row.c.index];
				writer.Add(b, c);
				if (writer.count < limit)
					writer.Add(c, a);
			}
		}
	}
}

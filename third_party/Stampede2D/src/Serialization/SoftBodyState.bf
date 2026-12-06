using System;
using Stampede2D.Bodies;
using Stampede2D.Deformables;

namespace Stampede2D.Serialization;

// The provider envelope carries the length. An empty section means disabled.
// Runtime owners and all contact/prediction scratch are reconstructed.
static class SoftBodyState
{
	// Headers and counts, live slots with anchors and ordinals, rows, and boundary tokens.
	public static int MaxBytes(SoftBodySettings settings)
		=> 77 + (settings.clothContactCapacity > 0 ? 6 + 8 * settings.particleCapacity + 36 * settings.clothContactCapacity : 0)
			+ (settings.seamCapacity > 0 ? 24 + 29 * settings.seamCapacity : 0) + 68 * settings.particleCapacity + 33 * settings.constraintCapacity + 4 * settings.boundaryCapacity;

	public static void Write(WorldSoftBodies system, ref PhysicsSnapshot.Writer writer)
	{
		let settings = system.settings;
		writer.WriteI32(settings.particleCapacity);
		writer.WriteI32(settings.constraintCapacity);
		writer.WriteI32(settings.boundaryCapacity);
		writer.WriteI32(settings.contactCapacity);
		writer.WriteI32(settings.seamCapacity);
		writer.WriteI32(settings.clothContactCapacity);
		writer.WriteU32(settings.filter.categoryBits);
		writer.WriteU32(settings.filter.maskBits);
		writer.WriteI32(settings.filter.groupIndex);
		writer.WriteFloat(settings.friction);

		let pool = system.particles;
		writer.WriteI32(pool.[Friend]slotCount);
		writer.WriteU64(pool.[Friend]lastToken);
		writer.WriteU64(pool.[Friend]capacityRejections);
		for (int slot < pool.[Friend]slotCount)
		{
			uint64 token = pool.[Friend]tokens[slot];
			writer.WriteU32(pool.[Friend]generations[slot]);
			writer.WriteU64(token);
			if (token == 0)
				continue;
			let state = pool.[Friend]ReadState(slot);
			writer.WriteVector(state.definition.position);
			writer.WriteVector(state.definition.velocity);
			writer.WriteFloat(state.definition.radius);
			writer.WriteFloat(state.definition.inverseMass);
			writer.WriteVector(state.previousPosition);
			writer.WriteVector(state.force);
			let anchor = system.anchors[slot];
			writer.WriteU32(anchor.token);
			if (anchor.token != 0)
				writer.WriteVector(anchor.local);
		}
		writer.WriteI32List(pool.[Friend]activeSlots);
		writer.WriteI32List(pool.[Friend]freeSlots);
		int rows = system.constraints.[Friend]count;
		writer.WriteI32(rows);
		for (int i < rows)
		{
			let row = system.constraints.[Friend]rows[i];
			writer.WriteU8((uint8)row.kind);
			writer.WriteI32(row.a.index);
			writer.WriteI32(row.b.index);
			writer.WriteI32(row.kind == .Area ? row.c.index : -1);
			writer.WriteFloat(row.restValue);
			writer.WriteVector(row.restAxis);
			writer.WriteFloat(row.compliance);
			writer.WriteFloat(row.dampingRate);
		}
		int boundaries = system.coupling.[Friend]boundaryCount;
		writer.WriteI32(boundaries);
		for (int i < boundaries)
			writer.WriteU32(system.coupling.[Friend]registrations[i].token);
		writer.WriteBool(system.hasCloth);
		if (system.cloth != null)
			WriteCloth(system.cloth, ref writer);
		if (system.selfCollision != null)
			WriteClothContacts(system.selfCollision, pool.[Friend]slotCount, ref writer);
	}

	public static bool ReadSettings(ref PhysicsSnapshot.Reader reader, out SoftBodySettings settings)
	{
		settings = default;
		int group = default;
		if (!(reader.ReadI32(out settings.particleCapacity) && reader.ReadI32(out settings.constraintCapacity)
			&& reader.ReadI32(out settings.boundaryCapacity) && reader.ReadI32(out settings.contactCapacity)
			&& reader.ReadI32(out settings.seamCapacity) && reader.ReadI32(out settings.clothContactCapacity)
			&& reader.ReadU32(out settings.filter.categoryBits) && reader.ReadU32(out settings.filter.maskBits)
			&& reader.ReadI32(out group) && reader.ReadFloat(out settings.friction)))
			return false;
		settings.filter.groupIndex = (int32)group;
		return !settings.filter.IsUnset && settings.Validate() == .Success;
	}

	// The caller rolls back the rigid state if any reference or value fails.
	public static bool Read(PhysicsWorld world, Span<uint8> bytes, out WorldSoftBodies system)
	{
		system = null;
		if (bytes.Length == 0)
			return true;
		PhysicsSnapshot.Reader reader = .(bytes);
		SoftBodySettings settings;
		int slots = default;
		uint64 lastToken = default, rejections = default;
		if (!ReadSettings(ref reader, out settings)
			|| !reader.ReadCount(out slots, 12) || slots > settings.particleCapacity
			|| !reader.ReadU64(out lastToken) || !reader.ReadU64(out rejections)
			|| WorldSoftBodies.Create(world, settings, out system) != .Success)
			return false;

		if (ReadParticles(world, system, slots, lastToken, rejections, ref reader)
			&& ReadRows(system, ref reader) && ReadBoundaries(system, ref reader) && reader.ReadBool(out system.hasCloth)
			&& ReadCloth(system, ref reader) && ReadClothContacts(system, slots, lastToken, ref reader)
			&& reader.position == bytes.Length)
			return true;
		DeleteAndNullify!(system);
		return false;
	}

	private static void WriteClothContacts(ClothSelfCollision collision, int slots, ref PhysicsSnapshot.Writer writer)
	{
		for (int slot < slots)
			writer.WriteU64(collision.meshTokens[slot]);
		writer.WriteBool(collision.saturated);
		writer.WriteBool(collision.candidateLimitReached);
		writer.WriteI32(collision.contacts.Count);
		for (let contact in collision.contacts)
		{
			writer.WriteU64(contact.particleA);
			writer.WriteU64(contact.particleB);
			writer.WriteVector(contact.point);
			writer.WriteVector(contact.normal);
			writer.WriteFloat(contact.depth);
		}
	}

	private static bool ReadClothContacts(WorldSoftBodies system, int slots, uint64 lastToken,
		ref PhysicsSnapshot.Reader reader)
	{
		let collision = system.selfCollision;
		if (collision == null)
			return true;
		let pool = system.particles;
		for (int slot < slots)
		{
			if (!reader.ReadU64(let mesh) || mesh > pool.[Friend]tokens[slot] || (mesh != 0 && !system.hasCloth))
				return false;
			collision.meshTokens[slot] = mesh;
		}
		for (int slot in pool.[Friend]activeSlots)
		{
			uint64 mesh = collision.meshTokens[slot];
			if (mesh != 0 && pool.TryResolve(mesh, let origin) && collision.meshTokens[origin.index] != mesh)
				return false;
		}
		let seams = system.cloth;
		if (seams != null)
		{
			for (int i < seams.count)
			{
				let seam = seams.seams[i];
				uint64 mesh = collision.meshTokens[seam.a.index];
				if (mesh == 0 || collision.meshTokens[seam.b.index] != mesh
					|| collision.meshTokens[seam.copyA.index] != mesh || collision.meshTokens[seam.copyB.index] != mesh)
					return false;
			}
		}
		int count = default;
		if (!reader.ReadBool(out collision.saturated) || !reader.ReadBool(out collision.candidateLimitReached)
			|| !reader.ReadCount(out count, 36)
			|| count > system.settings.clothContactCapacity || (!system.hasCloth && (count != 0 || collision.saturated || collision.candidateLimitReached)))
			return false;
		ClothSelfContact previous = default;
		for (int i < count)
		{
			ClothSelfContact contact = default;
			if (!reader.ReadU64(out contact.particleA) || contact.particleA == 0
				|| !reader.ReadU64(out contact.particleB) || contact.particleA >= contact.particleB || contact.particleB > lastToken
				|| !previous.[Friend]Before(contact) || !reader.ReadVector(out contact.point) || !ParticleStorage.[Friend]Finite(contact.point)
				|| !reader.ReadVector(out contact.normal) || !(Math.Abs(contact.normal.LengthSquared - 1) <= 0.001f)
				|| !reader.ReadFloat(out contact.depth) || !ClothMesh.Nonnegative(contact.depth))
				return false;
			collision.contacts.Add(contact);
			previous = contact;
		}
		return true;
	}

	private static bool ReadParticles(PhysicsWorld world, WorldSoftBodies system, int slots, uint64 lastToken,
		uint64 rejections, ref PhysicsSnapshot.Reader reader)
	{
		let pool = system.particles;
		pool.[Friend]slotCount = slots;
		pool.[Friend]lastToken = lastToken;
		pool.[Friend]capacityRejections = rejections;
		for (int slot < slots)
		{
			uint32 generation = default;
			uint64 token = default;
			if (!reader.ReadU32(out generation) || generation == 0
				|| !reader.ReadU64(out token) || token > lastToken)
				return false;
			pool.[Friend]generations[slot] = generation;
			pool.[Friend]tokens[slot] = token;
			if (token == 0)
				continue;

			ParticleDef definition = default;
			Vector2D previous = default, force = default;
			uint32 bodyToken = default;
			if (!reader.ReadVector(out definition.position) || !reader.ReadVector(out definition.velocity)
				|| !reader.ReadFloat(out definition.radius) || !reader.ReadFloat(out definition.inverseMass)
				|| !ParticleStorage.[Friend]Valid(definition) || !reader.ReadVector(out previous)
				|| !ParticleStorage.[Friend]FiniteBounds(previous, definition.radius)
				|| !reader.ReadVector(out force) || !ParticleStorage.[Friend]Finite(force)
				|| !reader.ReadU32(out bodyToken))
				return false;
			if (definition.inverseMass == 0 && (definition.velocity != .Zero || force != .Zero))
				return false;
			if (bodyToken != 0)
			{
				Vector2D local = default;
				BodyId id = default;
				if (definition.inverseMass != 0 || !reader.ReadVector(out local) || !ParticleStorage.[Friend]Finite(local)
					|| !world.TryGetBodyId(bodyToken, out id))
					return false;
				system.anchors[slot] = .{ token = bodyToken, local = local, body = id };
			}
			pool.[Friend]WriteDefinition(slot, definition);
			pool.[Friend]previousPositions[slot] = previous;
			pool.[Friend]forces[slot] = force;
		}

		if (!reader.ReadCount(let live, 4) || live > slots)
			return false;
		uint64 previousToken = 0;
		for (int i < live)
		{
			if (!reader.ReadI32(let slot) || slot < 0 || slot >= slots || pool.[Friend]tokens[slot] <= previousToken)
				return false;
			previousToken = pool.[Friend]tokens[slot];
			pool.[Friend]activeSlots.Add(slot);
		}

		if (!reader.ReadCount(let free, 4) || free > slots - live)
			return false;
		bool[ParticleStorage.MaxCapacity] seen = default;
		for (int i < free)
		{
			if (!reader.ReadI32(let slot) || slot < 0 || slot >= slots || seen[slot]
				|| pool.[Friend]tokens[slot] != 0 || pool.[Friend]generations[slot] == uint32.MaxValue)
				return false;
			seen[slot] = true;
			pool.[Friend]freeSlots.Add(slot);
		}
		int active = 0;
		for (int slot < slots)
		{
			if (pool.[Friend]tokens[slot] != 0)
				active++;
			else if (pool.[Friend]generations[slot] != uint32.MaxValue && !seen[slot])
				return false;
		}
		return active == live;
	}

	private static bool ReadRows(WorldSoftBodies system, ref PhysicsSnapshot.Reader reader)
	{
		if (!reader.ReadCount(let count, 33) || count > system.constraints.Capacity)
			return false;
		let pool = system.particles;
		let rows = system.constraints.[Friend]rows;
		for (int i < count)
		{
			SoftConstraintRow row = default;
			uint8 kind = default;
			int c = default;
			if (!reader.ReadU8(out kind) || kind > (uint8)SoftConstraintKind.Weld
				|| !ReadVertex(pool, ref reader, out row.a) || !ReadVertex(pool, ref reader, out row.b)
				|| !reader.ReadI32(out c) || !reader.ReadFloat(out row.restValue)
				|| !reader.ReadVector(out row.restAxis) || !reader.ReadFloat(out row.compliance)
				|| !reader.ReadFloat(out row.dampingRate))
				return false;
			row.kind = (SoftConstraintKind)kind;
			if (row.kind == .Area)
			{
				if (!LiveSlot(pool, c) || row.restAxis != .Zero)
					return false;
				row.c = pool.[Friend]HandleAt(c);
				if (row.a.token >= row.b.token || row.a.token >= row.c.token || row.b.token == row.c.token)
					return false;
			}
			else
			{
				if (c != -1 || row.a.token >= row.b.token || !ParticleStorage.[Friend]Finite(row.restAxis))
					return false;
			}
			bool validRest = row.kind == .Weld
				? row.restValue == 0 && row.restAxis == .Zero && row.compliance == 0 && row.dampingRate == 0
				: row.restValue > 0 && row.restValue <= float.MaxValue;
			if (!(validRest && row.compliance >= 0 && row.compliance <= float.MaxValue
				&& row.dampingRate >= 0 && row.dampingRate <= float.MaxValue)
				|| (i > 0 && !SoftConstraints.[Friend]Before(rows[i - 1], row)))
				return false;
			rows[i] = row;
		}
		system.constraints.[Friend]count = count;
		return true;
	}

	private static void WriteCloth(ClothSeams cloth, ref PhysicsSnapshot.Writer writer)
	{
		writer.WriteI32(cloth.count);
		for (int i < cloth.count)
		{
			let seam = cloth.seams[i];
			writer.WriteI32(seam.a.index);
			writer.WriteI32(seam.b.index);
			writer.WriteI32(seam.copyA.index);
			writer.WriteI32(seam.copyB.index);
			writer.WriteFloat(seam.restLength);
			writer.WriteFloat(seam.openingStrain);
			writer.WriteFloat(seam.reactionForce);
			writer.WriteU8(seam.streak);
		}
		writer.WriteI32(cloth.eventCount);
		for (int i < cloth.eventCount)
			writer.WriteU32(cloth.events[i]);
	}

	private static bool ReadCloth(WorldSoftBodies system, ref PhysicsSnapshot.Reader reader)
	{
		let cloth = system.cloth;
		let constraints = system.constraints;
		if (cloth != null)
		{
			if (!reader.ReadCount(out cloth.count, 29) || cloth.count > cloth.seams.Count || (cloth.count > 0 && !system.hasCloth))
				return false;
			let pool = system.particles;
			for (int i < cloth.count)
			{
				ref ClothSeams.Seam seam = ref cloth.seams[i];
				if (!ReadVertex(pool, ref reader, out seam.a) || !ReadVertex(pool, ref reader, out seam.b)
					|| !ReadVertex(pool, ref reader, out seam.copyA) || !ReadVertex(pool, ref reader, out seam.copyB)
					|| seam.a.token == seam.b.token || seam.a.token == seam.copyA.token || seam.a.token == seam.copyB.token
					|| seam.b.token == seam.copyA.token || seam.b.token == seam.copyB.token || seam.copyA.token == seam.copyB.token
					|| !reader.ReadFloat(out seam.restLength) || !(seam.restLength > 0 && seam.restLength <= float.MaxValue)
					|| !reader.ReadFloat(out seam.openingStrain) || !ClothMesh.Nonnegative(seam.openingStrain)
					|| !reader.ReadFloat(out seam.reactionForce) || !ClothMesh.Nonnegative(seam.reactionForce)
					|| !reader.ReadU8(out seam.streak) || seam.streak > ClothSeams.Torn
					|| (seam.streak != 0 && seam.openingStrain == 0 && seam.reactionForce == 0))
					return false;
				if (seam.streak != ClothSeams.Torn && (constraints.[Friend]WeldIndex(seam.a, seam.copyA) < 0
					|| constraints.[Friend]WeldIndex(seam.b, seam.copyB) < 0))
					return false;
			}
			if (!reader.ReadCount(out cloth.eventCount, 4) || cloth.eventCount > ClothSeams.MaxTears)
				return false;
			uint32 previous = 0;
			for (int i < cloth.eventCount)
			{
				if (!reader.ReadU32(let id) || id <= previous || id > (uint32)cloth.count
				|| cloth.seams[(int)id - 1].streak != ClothSeams.Torn)
					return false;
				cloth.events[i] = id;
				previous = id;
			}
		}
		for (int i < constraints.[Friend]count)
		{
			let row = constraints.[Friend]rows[i];
			if (row.kind == .Weld && (cloth == null || !cloth.HasWeld(row.a, row.b)))
				return false;
		}
		return true;
	}

	private static bool LiveSlot(ParticleStorage pool, int slot)
		=> slot >= 0 && slot < pool.[Friend]slotCount && pool.[Friend]tokens[slot] != 0;

	private static bool ReadVertex(ParticleStorage pool, ref PhysicsSnapshot.Reader reader, out ParticleHandle vertex)
	{
		vertex = default;
		if (!reader.ReadI32(let slot) || !LiveSlot(pool, slot))
			return false;
		vertex = pool.[Friend]HandleAt(slot);
		return true;
	}

	private static bool ReadBoundaries(WorldSoftBodies system, ref PhysicsSnapshot.Reader reader)
	{
		if (!reader.ReadCount(let count, 4) || count > system.settings.boundaryCapacity)
			return false;
		uint32 previous = 0;
		for (int i < count)
		{
			if (!reader.ReadU32(let token) || token <= previous || system.coupling.RegisterBoundary(token) != .Success)
				return false;
			previous = token;
		}
		return true;
	}
}

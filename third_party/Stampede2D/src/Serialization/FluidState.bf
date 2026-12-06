using System;
using Stampede2D.Deformables;
using Stampede2D.Fluids;

namespace Stampede2D.Serialization;

static class FluidState
{
	public static int MaxBytes(FluidSettings settings) => 101 + 40 * settings.particleCapacity + 4 * settings.boundaryCapacity;

	public static void Write(WorldFluids fluid, ref PhysicsSnapshot.Writer writer)
	{
		let settings = fluid.settings;
		let parameters = settings.parameters;
		writer.WriteI32(settings.particleCapacity);
		writer.WriteI32(settings.pairCapacity);
		writer.WriteI32(settings.boundaryCapacity);
		writer.WriteI32(settings.contactCapacity);
		writer.WriteU32(settings.filter.categoryBits);
		writer.WriteU32(settings.filter.maskBits);
		writer.WriteI32(settings.filter.groupIndex);
		writer.WriteFloat(settings.friction);
		writer.WriteFloat(parameters.particleRadius);
		writer.WriteFloat(parameters.supportRadius);
		writer.WriteFloat(parameters.particleMass);
		writer.WriteFloat(parameters.restDensity);
		writer.WriteFloat(parameters.viscosity);
		writer.WriteBool(parameters.useBounds);
		writer.WriteAABB(parameters.bounds);

		let particles = fluid.pool.[Friend]particles;
		writer.WriteI32(particles.[Friend]slotCount);
		writer.WriteU64(particles.[Friend]lastToken);
		writer.WriteU64(particles.[Friend]capacityRejections);
		for (int slot < particles.[Friend]slotCount)
		{
			let token = particles.[Friend]tokens[slot];
			writer.WriteU32(particles.[Friend]generations[slot]);
			writer.WriteU64(token);
			if (token == 0)
				continue;
			writer.WriteVector(particles.[Friend]positions[slot]);
			writer.WriteVector(particles.[Friend]velocities[slot]);
			writer.WriteVector(particles.[Friend]previousPositions[slot]);
		}
		writer.WriteI32List(particles.[Friend]activeSlots);
		writer.WriteI32List(particles.[Friend]freeSlots);
		writer.WriteI32(fluid.boundaryCount);
		for (int i < fluid.boundaryCount)
			writer.WriteU32(fluid.BoundaryToken(i));
	}

	public static bool ReadSettings(ref PhysicsSnapshot.Reader reader, out FluidSettings settings)
	{
		settings = default;
		ref FluidParameters p = ref settings.parameters;
		int group = 0;
		bool valid = reader.ReadI32(out settings.particleCapacity) && reader.ReadI32(out settings.pairCapacity)
			&& reader.ReadI32(out settings.boundaryCapacity) && reader.ReadI32(out settings.contactCapacity)
			&& reader.ReadU32(out settings.filter.categoryBits) && reader.ReadU32(out settings.filter.maskBits)
			&& reader.ReadI32(out group) && reader.ReadFloat(out settings.friction)
			&& reader.ReadFloat(out p.particleRadius) && reader.ReadFloat(out p.supportRadius)
			&& reader.ReadFloat(out p.particleMass) && reader.ReadFloat(out p.restDensity) && reader.ReadFloat(out p.viscosity)
			&& reader.ReadBool(out p.useBounds) && reader.ReadAABB(out p.bounds)
			&& (p.useBounds || (p.bounds.min == .Zero && p.bounds.max == .Zero));
		settings.filter.groupIndex = (int32)group;
		return valid && !settings.filter.IsUnset;
	}

	public static bool Read(PhysicsWorld world, Span<uint8> bytes, out WorldFluids fluid)
	{
		fluid = null;
		if (bytes.Length == 0)
			return true;
		PhysicsSnapshot.Reader reader = .(bytes);
		FluidSettings settings = default;
		int slots = 0;
		uint64 lastToken = 0, rejections = 0;
		if (!ReadSettings(ref reader, out settings)
			|| !reader.ReadCount(out slots, 12) || slots > settings.particleCapacity
			|| !reader.ReadU64(out lastToken) || !reader.ReadU64(out rejections)
			|| WorldFluids.Create(world, settings, out fluid) != .Success)
			return false;

		if (ReadParticles(fluid.pool, slots, lastToken, rejections, ref reader)
			&& ReadBoundaries(fluid, ref reader) && reader.position == bytes.Length)
			return true;
		DeleteAndNullify!(fluid);
		return false;
	}

	private static bool ReadParticles(FluidStorage pool, int slots, uint64 lastToken, uint64 rejections,
		ref PhysicsSnapshot.Reader reader)
	{
		let particles = pool.[Friend]particles;
		particles.[Friend]slotCount = slots;
		particles.[Friend]lastToken = lastToken;
		particles.[Friend]capacityRejections = rejections;
		int liveSlots = 0;
		for (int slot < slots)
		{
			uint32 generation = 0;
			uint64 token = 0;
			if (!reader.ReadU32(out generation) || generation == 0 || !reader.ReadU64(out token) || token > lastToken)
				return false;
			particles.[Friend]generations[slot] = generation;
			particles.[Friend]tokens[slot] = token;
			if (token == 0)
				continue;

			Vector2D position = default, velocity = default, previous = default;
			if (!reader.ReadVector(out position) || !reader.ReadVector(out velocity) || !reader.ReadVector(out previous)
				|| !pool.[Friend]Supports(position) || !pool.[Friend]Supports(previous)
				|| !ParticleStorage.[Friend]FiniteBounds(previous, pool.parameters.particleRadius))
				return false;
			let definition = pool.[Friend]Definition(position, velocity);
			if (!ParticleStorage.[Friend]Valid(definition))
				return false;
			particles.[Friend]WriteDefinition(slot, definition);
			particles.[Friend]previousPositions[slot] = previous;
			liveSlots++;
		}

		if (!reader.ReadCount(let live, 4) || live != liveSlots)
			return false;
		uint64 previousToken = 0;
		for (int i < live)
		{
			if (!reader.ReadI32(let slot) || slot < 0 || slot >= slots || particles.[Friend]tokens[slot] <= previousToken)
				return false;
			previousToken = particles.[Friend]tokens[slot];
			particles.[Friend]activeSlots.Add(slot);
		}

		if (!reader.ReadCount(let free, 4) || free > slots - live)
			return false;
		bool[ParticleStorage.MaxCapacity] seen = default;
		for (int i < free)
		{
			if (!reader.ReadI32(let slot) || slot < 0 || slot >= slots || seen[slot]
				|| particles.[Friend]tokens[slot] != 0 || particles.[Friend]generations[slot] == uint32.MaxValue)
				return false;
			seen[slot] = true;
			particles.[Friend]freeSlots.Add(slot);
		}
		for (int slot < slots)
			if (particles.[Friend]tokens[slot] == 0 && !seen[slot] && particles.[Friend]generations[slot] != uint32.MaxValue)
				return false;
		return true;
	}

	private static bool ReadBoundaries(WorldFluids fluid, ref PhysicsSnapshot.Reader reader)
	{
		if (!reader.ReadCount(let count, 4) || count > fluid.settings.boundaryCapacity)
			return false;
		uint32 previous = 0;
		for (int i < count)
		{
			if (!reader.ReadU32(let token) || token <= previous || fluid.Register(token) != .Success)
				return false;
			previous = token;
		}
		return true;
	}
}

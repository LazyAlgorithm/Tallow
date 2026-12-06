using System;
using Stampede2D.Deformables;
using Stampede2D.Fluids;

namespace Stampede2D;

extension PhysicsWorld
{
	private WorldFluids fluids ~ delete _;

	public ParticleResult EnableFluids(FluidSettings settings)
	{
		using (syncMonitor.Enter())
		{
			if (fluids != null)
				return .InvalidInput;
			let result = WorldFluids.Create(this, settings, let created);
			if (result != .Success)
				return result;
			if (!created.FitsWith(softBodies))
			{
				delete created;
				return .CapacityExceeded;
			}
			fluids = created;
			return .Success;
		}
	}

	public void DisableFluids()
	{
		using (syncMonitor.Enter())
			DeleteAndNullify!(fluids);
	}

	public ParticleResult CreateFluidParticle(Vector2D position, Vector2D velocity, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
			return fluids?.pool.Create(position, velocity, out handle) ?? .InvalidHandle;
	}

	public ParticleResult SetFluidParticle(ParticleHandle handle, Vector2D position, Vector2D velocity)
	{
		using (syncMonitor.Enter())
			return fluids?.pool.Set(handle, position, velocity) ?? .InvalidHandle;
	}

	public ParticleResult RemoveFluidParticle(ParticleHandle handle)
	{
		using (syncMonitor.Enter())
			return fluids?.pool.Remove(handle) ?? .InvalidHandle;
	}

	public bool TryGetFluidParticle(ParticleHandle handle, out ParticleState state)
	{
		state = default;
		using (syncMonitor.Enter())
			return fluids?.pool.TryGet(handle, out state) ?? false;
	}

	public bool TryGetFluidParticleAt(int ordinal, out ParticleHandle handle, out ParticleState state)
	{
		handle = default;
		state = default;
		using (syncMonitor.Enter())
			return fluids?.pool.TryGetAt(ordinal, out handle, out state) ?? false;
	}

	public bool TryResolveFluidParticle(uint64 token, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
			return fluids?.pool.[Friend]particles.TryResolve(token, out handle) ?? false;
	}

	public ParticleResult RegisterFluidBoundary(uint32 colliderToken)
	{
		using (syncMonitor.Enter())
			return fluids?.Register(colliderToken) ?? .InvalidHandle;
	}

	public bool UnregisterFluidBoundary(uint32 colliderToken)
	{
		using (syncMonitor.Enter())
			return fluids?.Unregister(colliderToken) ?? false;
	}

	public bool TryGetFluidStatus(out FluidStatus status)
	{
		status = default;
		using (syncMonitor.Enter())
		{
			if (fluids == null)
				return false;
			status = fluids.status;
			status.particles = fluids.pool.GetParticleStats();
			status.boundaryCount = fluids.boundaryCount;
			status.reservedBytes = fluids.ReservedBytes;
			return true;
		}
	}

	public bool TryGetFluidContact(int ordinal, out FluidContact contact)
	{
		contact = default;
		using (syncMonitor.Enter())
			return fluids?.TryGetContact(ordinal, out contact) ?? false;
	}
}

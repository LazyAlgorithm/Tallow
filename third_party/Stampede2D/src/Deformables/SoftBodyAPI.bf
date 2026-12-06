using System;
using Stampede2D.Deformables;

namespace Stampede2D;

extension PhysicsWorld
{
	private WorldSoftBodies softBodies ~ delete _;

	// One bounded reservation per world, shared by all disconnected meshes.
	public ParticleResult EnableSoftBodies(SoftBodySettings settings)
	{
		using (syncMonitor.Enter())
		{
			if (softBodies != null)
				return .InvalidInput;
			let result = WorldSoftBodies.Create(this, settings, let created);
			if (result != .Success)
				return result;
			if (fluids != null && !fluids.FitsWith(created))
			{
				delete created;
				return .CapacityExceeded;
			}
			softBodies = created;
			return .Success;
		}
	}

	public void DisableSoftBodies()
	{
		using (syncMonitor.Enter())
			DeleteAndNullify!(softBodies);
	}

	public ParticleResult CreateSoftParticle(ParticleDef definition, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
			return softBodies?.particles.Create(definition, out handle) ?? .InvalidHandle;
	}

	public ParticleResult RemoveSoftParticle(ParticleHandle handle)
	{
		using (syncMonitor.Enter())
			return softBodies?.Remove(handle) ?? .InvalidHandle;
	}

	public ParticleResult SetSoftParticle(ParticleHandle handle, ParticleDef definition)
	{
		using (syncMonitor.Enter())
		{
			if (softBodies == null || !softBodies.particles.[Friend]IsLive(handle))
				return .InvalidHandle;
			if (softBodies.anchors[handle.index].token != 0)
				return .InvalidInput;
			return softBodies.particles.Set(handle, definition);
		}
	}

	// Accumulates a force for the next successful particle substep.
	public ParticleResult AddSoftForce(ParticleHandle handle, Vector2D force)
	{
		using (syncMonitor.Enter())
			return softBodies?.particles.AddForce(handle, force) ?? .InvalidHandle;
	}

	public bool TryGetSoftParticle(ParticleHandle handle, out ParticleState state)
	{
		state = default;
		using (syncMonitor.Enter())
			return softBodies?.particles.TryGet(handle, out state) ?? false;
	}

	public bool TryResolveSoftParticle(uint64 token, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
			return softBodies?.particles.TryResolve(token, out handle) ?? false;
	}

	public bool TryGetSoftParticleAt(int ordinal, out ParticleHandle handle, out ParticleState state)
	{
		handle = default;
		state = default;
		using (syncMonitor.Enter())
			return softBodies?.particles.TryGetAt(ordinal, out handle, out state) ?? false;
	}

	public ParticleResult AddSoftConstraint(SoftConstraintKind kind, ParticleHandle a, ParticleHandle b,
		ParticleHandle c, float compliance, float dampingRate = 0)
	{
		using (syncMonitor.Enter())
		{
			if (softBodies == null)
				return .InvalidHandle;
			switch (kind)
			{
			case .Stretch: return softBodies.constraints.AddStretch(a, b, compliance, dampingRate);
			case .Area: return softBodies.constraints.AddArea(a, b, c, compliance, dampingRate);
			case .Bend: return softBodies.constraints.AddBend(a, b, compliance, dampingRate);
			default: return .InvalidInput;
			}
		}
	}

	public bool TryGetSoftConstraint(int ordinal, out SoftConstraintRow row)
	{
		row = default;
		using (syncMonitor.Enter())
			return softBodies?.constraints.TryGetAt(ordinal, out row) ?? false;
	}

	public void ClearSoftConstraints()
	{
		using (syncMonitor.Enter())
		{
			if (softBodies == null)
				return;
			let constraints = softBodies.constraints;
			let rows = constraints.[Friend]rows;
			int count = constraints.[Friend]count;
			int kept = 0;
			for (int i = 0; i < count; i++)
				if (rows[i].kind == .Weld)
					rows[kept++] = rows[i];
			constraints.[Friend]count = kept;
		}
	}

	// Attach an already pinned vertex in body-origin local coordinates.
	// A zero body token detaches the vertex at its last sampled position.
	public ParticleResult SetSoftAnchor(ParticleHandle handle, uint32 bodyToken, Vector2D localPoint = default)
	{
		using (syncMonitor.Enter())
		{
			if (softBodies == null || !softBodies.particles.[Friend]IsLive(handle))
				return .InvalidHandle;
			if (bodyToken == 0)
			{
				softBodies.anchors[handle.index] = default;
				return .Success;
			}
			if (!TryGetBodyId(bodyToken, let id))
				return .InvalidHandle;
			let pool = softBodies.particles;
			int body = (int)id.index;
			let point = storage.positions[body] + localPoint.Rotate(storage.rotations[body]);
			if (pool.[Friend]inverseMasses[handle.index] != 0 || !ParticleStorage.[Friend]Finite(localPoint)
				|| !ParticleStorage.[Friend]FiniteBounds(point, pool.[Friend]radii[handle.index]))
				return .InvalidInput;
			softBodies.anchors[handle.index] = .{ token = bodyToken, body = id, local = localPoint };
			return .Success;
		}
	}

	public ParticleResult RegisterSoftBoundary(uint32 shapeToken)
	{
		using (syncMonitor.Enter())
			return softBodies?.coupling.RegisterBoundary(shapeToken) ?? .InvalidHandle;
	}

	public bool UnregisterSoftBoundary(uint32 shapeToken)
	{
		using (syncMonitor.Enter())
			return softBodies?.coupling.UnregisterBoundary(shapeToken) ?? false;
	}

	public bool TryGetSoftBodyStatus(out SoftBodyStatus status)
	{
		status = default;
		using (syncMonitor.Enter())
		{
			if (softBodies == null)
				return false;
			status = softBodies.ReadStatus();
			return true;
		}
	}

	// Contacts from the latest completed soft tick in particle/shape token order.
	public bool TryGetSoftContact(int ordinal, out SoftBoundaryContact contact)
	{
		contact = default;
		using (syncMonitor.Enter())
			return softBodies?.coupling.TryGetContact(ordinal, out contact) ?? false;
	}
}

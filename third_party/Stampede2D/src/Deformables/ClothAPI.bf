using System;
using Stampede2D.Deformables;

namespace Stampede2D;

extension PhysicsWorld
{
	// Builds a CCW planar triangle mesh, including strips authored as adjacent triangles.
	// Output spans receive vertex handles and stable seam IDs in authored order on success.
	public ParticleResult BuildCloth(Span<ParticleDef> vertices, Span<ClothTriangle> triangles,
		ClothMaterial material, Span<ParticleHandle> handles, Span<ClothSeamDef> seams = default,
		Span<uint32> edgeIds = default)
	{
		using (syncMonitor.Enter())
		{
			if (softBodies == null)
				return .InvalidHandle;
			return ClothMesh.Build(softBodies, vertices, triangles, material, seams, handles, edgeIds);
		}
	}

	// Latest tick's self-contacts, sorted by the two persistent particle tokens.
	public bool TryGetClothSelfContact(int ordinal, out ClothSelfContact contact)
	{
		contact = default;
		using (syncMonitor.Enter())
		{
			let collision = softBodies?.selfCollision;
			if (collision == null || ordinal < 0 || ordinal >= collision.contacts.Count)
				return false;
			contact = collision.contacts[ordinal];
			return true;
		}
	}

	public int ClothTearCount
	{
		get
		{
			using (syncMonitor.Enter())
				return softBodies?.cloth?.eventCount ?? 0;
		}
	}

	public bool TryGetClothTear(int ordinal, out ClothTear tear)
	{
		tear = default;
		using (syncMonitor.Enter())
			return softBodies?.cloth?.TryGetEvent(ordinal, out tear) ?? false;
	}
}

using System;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D.Collision;

// One contact within a manifold. featureId identifies the pair of shape
// features (reference face, incident face, cap or endpoint) that produced the
// point, so the warm-started solver can match cached impulses across ticks.
// normalImpulse and tangentImpulse hold the accumulated solver impulses used by
// warm starting; the P2b narrowphase leaves them zero and P3b fills them.
public struct ContactPoint
{
	public Vector2D position;    // World-space contact position
	public float penetration;    // Positive overlap depth along the manifold normal
	public uint32 featureId;     // Deterministic feature pair / point identifier
	public float normalImpulse;  // Accumulated normal impulse (warm start)
	public float tangentImpulse; // Accumulated tangent impulse (warm start)
}

// A contact manifold holds up to two contact points for the pair. The normal
// always points from bodyB toward bodyA, and points are ordered deterministically
// by the narrowphase so the same pair produces the same manifold regardless of
// which order the broadphase reports it in.
public struct ContactManifold
{
	public const int MaxPoints = 2;

	public BodyId bodyA;
	public BodyId bodyB;
	public int32 shapeA;         // Shape meta index of the collider on bodyA
	public int32 shapeB;
	public Vector2D normal;      // Points from bodyB toward bodyA
	public uint64 pairKey;       // Canonical pair key, independent of argument order
	public uint64 subKey;        // Decomposed shape sub-key (chain shape index + segment), 0 otherwise
	public ColliderType typeA;
	public ColliderType typeB;
	public bool isSensor;        // Sensors generate events but no impulse response
	public uint32 color;         // Deterministic debug color derived from pairKey
	public int pointCount;
	public ContactPoint[MaxPoints] points;

	// Pair material of a solid manifold, filled before the solver (after the
	// one-way test and the contact filter).
	public float friction;
	public float restitution;
	public float tangentSpeed;

	// Legacy single-point convenience: the deepest contact.
	public Vector2D contactPoint => points[0].position;

	// Every point is still a gap wider than the slop (only with speculative contacts on).
	public bool IsSpeculative
	{
		get
		{
			for (int i = 0; i < pointCount; i++)
			{
				if (points[i].penetration >= -PhysicsSettings.LinearSlop)
					return false;
			}
			return pointCount > 0;
		}
	}

	// Speculative and never pushed: invisible to post-solve reports and the cache.
	public bool IsUntouched
	{
		get
		{
			if (!IsSpeculative)
				return false;
			for (int i = 0; i < pointCount; i++)
			{
				if (points[i].normalImpulse > 0.0f)
					return false;
			}
			return true;
		}
	}

	public float MaxPenetration
	{
		get
		{
			float result = 0.0f;
			for (int i = 0; i < pointCount; i++)
			{
				if (points[i].penetration > result)
					result = points[i].penetration;
			}
			return result;
		}
	}

	public void AddPoint(Vector2D position, float penetration, uint32 featureId) mut
	{
		if (pointCount >= MaxPoints)
			return;

		ContactPoint point = .();
		point.position = position;
		point.penetration = penetration;
		point.featureId = featureId;
		points[pointCount] = point;
		pointCount++;
	}

	// Canonical pair key packs the two body indices in ascending order so the key
	// does not depend on canonical narrowphase ordering. Generations are not
	// packed in; cache consumers must validate the stored body handles.
	public static uint64 ComputePairKey(BodyId bodyA, BodyId bodyB)
	{
		uint32 lowIndex = bodyA.index <= bodyB.index ? bodyA.index : bodyB.index;
		uint32 highIndex = bodyA.index <= bodyB.index ? bodyB.index : bodyA.index;
		return ((uint64)lowIndex << 32) | (uint64)highIndex;
	}

	// Sub-key for a decomposed shape (currently chain segments): the owning shape
	// index in the high half and the segment index in the low half. A zero value
	// means the pair produced a single manifold from whole shapes.
	public static uint64 ComputeSubKey(int shapeIndex, int segmentIndex)
	{
		return ((uint64)(uint32)shapeIndex << 32) | (uint64)(uint32)segmentIndex;
	}

	// Key into PhysicsWorld.manifoldCache. A pair that produced a single manifold
	// keys directly on its pairKey so the common case stays a plain pair lookup;
	// decomposed sub-manifolds (chain segments) mix the sub-key in so every
	// manifold of the tick gets its own cache slot.
	public static uint64 ComputeCacheKey(uint64 pairKey, uint64 subKey)
	{
		if (subKey == 0)
			return pairKey;
		return pairKey ^ PhysicsMath.MixBits(subKey);
	}

	// Mirrors the manifold back to the caller's argument order after the
	// canonical (typeA <= typeB) dispatch computed it. Contact points keep their
	// order, so Detect(A, B) and Detect(B, A) share identical point arrays.
	public void SwapBodies() mut
	{
		BodyId previousA = bodyA;
		bodyA = bodyB;
		bodyB = previousA;

		int32 previousShape = shapeA;
		shapeA = shapeB;
		shapeB = previousShape;

		ColliderType previousType = typeA;
		typeA = typeB;
		typeB = previousType;

		normal = -normal;
	}
}

// Serialized form of one cached contact impulse. The warm-started solver stores
// more than this in PhysicsWorld.manifoldCache (matched by feature id), but a
// snapshot only needs the impulse values and the identity of the point that
// owned them. Entries are emitted in manifold order, so pairKey is non-decreasing
// and snapshots stay deterministic.
[System.Reflect(.NonStaticFields)]
public struct WarmStartImpulse
{
	public uint64 pairKey;
	public uint64 subKey;
	public uint32 featureId;
	public Vector2D position;      // World contact position (nearest-point matching)
	public float normalImpulse;
	public float tangentImpulse;

	public this(uint64 pairKey, uint64 subKey, uint32 featureId, Vector2D position, float normalImpulse, float tangentImpulse)
	{
		this.pairKey = pairKey;
		this.subKey = subKey;
		this.featureId = featureId;
		this.position = position;
		this.normalImpulse = normalImpulse;
		this.tangentImpulse = tangentImpulse;
	}
}

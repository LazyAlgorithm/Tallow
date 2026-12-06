using System;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// One solid collider pair as shown to the contact filter. bodyA's token is the
// lower one and normal points from bodyB toward bodyA. Only enabled, friction,
// restitution and tangentSpeed may be changed; they last for this tick only.
public struct ContactModification
{
	public uint32 bodyA;
	public uint32 bodyB;
	public int32 colliderA;
	public int32 colliderB;
	public Vector2D normal;
	public Vector2D point;
	public uint64 tick;

	public bool enabled;
	public float friction;
	public float restitution;
	// Conveyor speed of the pair (the sum of both colliders' surface speeds).
	public float tangentSpeed;
}

// Pre-solve hook. DETERMINISM-SENSITIVE: it must be pure, deciding from its
// argument and from captured data that every peer and every replay of that tick
// holds identically (it is not snapshotted or hashed). It runs serially, may run
// more than once per pair and tick (continuous sweep, RefreshContacts), and
// must not call back into the world or allocate.
public delegate void ContactFilterFunc(ref ContactModification modification);

// Contact modification: one-way colliders, conveyor surfaces and the filter.
// A rejected contact gets no impulse, contact event or Contacts entry; pair
// events and the geometric queries still see the overlap. Pairs with no awake
// body are not examined, so wake sleepers when the filter's captured data changes.
extension PhysicsWorld
{
	// A new one-way contact may be this deep, plus one tick of approach.
	private const float OneWaySlop = PhysicsSettings.LinearSlop * 4.0f;
	// Separating faster than this (m/s) is not an approach.
	private const float OneWaySeparatingSpeed = 0.01f;

	private ContactFilterFunc contactFilter;
	private uint64 contactFilterId;

	// The caller keeps ownership of the delegate; null removes it. filterId is the
	// caller's stable name for the filter's logic and captured data, used by
	// ComputeConfigFingerprint; with 0, different filters look alike there.
	public void SetContactFilter(ContactFilterFunc filter, uint64 filterId = 0)
	{
		using (syncMonitor.Enter())
		{
			contactFilter = filter;
			contactFilterId = filterId;
		}
	}

	// direction (collider frame) is the solid face: the other body collides only
	// while the contact normal toward it is within arc radians of it. Contacts
	// from any other side are ignored. A zero direction turns one-way off.
	public bool SetShapeOneWay(ShapeId shapeId, Vector2D direction, float arc = PhysicsMath.Pi * 0.25f)
	{
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex) || !(arc >= 0.0f && arc <= PhysicsMath.Pi)
				|| !(direction.LengthSquared < float.MaxValue))
				return CheckShapeSetting(false, shapeId);
			var meta = ref shapes.metas[metaIndex];
			meta.oneWayDirection = direction == .Zero ? .Zero : direction.Normalized;
			meta.oneWayCos = direction == .Zero ? 0.0f : PhysicsMath.Cos(arc);
			WakeAround(meta.bodyIndex);
			return true;
		}
	}

	// World-space solid direction and cosine of the accepted arc. False when the
	// shape is stale or not one-way.
	public bool TryGetShapeOneWay(ShapeId shapeId, out Vector2D direction, out float arcCos)
	{
		direction = .Zero;
		arcCos = 0.0f;
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex) || shapes.metas[metaIndex].oneWayDirection == .Zero)
				return false;
			var meta = ref shapes.metas[metaIndex];
			direction = meta.oneWayDirection.Rotate(meta.localRotation + storage.rotations[meta.bodyIndex]);
			arcCos = meta.oneWayCos;
			return true;
		}
	}

	// Conveyor surface: positive speed runs clockwise around the collider (a top
	// face carries toward +x). It acts only through friction.
	public bool SetShapeSurfaceVelocity(ShapeId shapeId, float speed)
	{
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex) || !(speed > float.MinValue && speed < float.MaxValue))
				return CheckShapeSetting(false, shapeId);
			shapes.metas[metaIndex].surfaceSpeed = speed;
			WakeAround(shapes.metas[metaIndex].bodyIndex);
			return true;
		}
	}

	// Whatever sleeps on a changed surface has to notice.
	private void WakeAround(int bodyIndex)
	{
		AABB bounds = storage.ComputeAABB(bodyIndex).Expanded(PhysicsSettings.BroadphaseMargin);
		for (int i = 0; i < storage.generations.Count; i++)
		{
			if (storage.active[i] && storage.IsSleeping(i) && storage.ComputeAABB(i).Overlaps(bounds))
				storage.WakeBody(i);
		}
	}

	// Fills the manifold's material values and applies one-way and the filter.
	// False when the contact must be ignored. Serial only.
	private bool ModifyContact(ref ContactManifold manifold, float deltaTime)
	{
		ShapeMeta metaA = shapes.metas[manifold.shapeA];
		ShapeMeta metaB = shapes.metas[manifold.shapeB];
		ContactModification material = .();
		FillContactMaterial(metaA, metaB, ref material);
		manifold.friction = material.friction;
		manifold.restitution = material.restitution;
		manifold.tangentSpeed = material.tangentSpeed;

		int indexA;
		int indexB;
		if (!storage.TryGetIndex(manifold.bodyA, out indexA))
			return true;
		if (!storage.TryGetIndex(manifold.bodyB, out indexB))
			return true;

		if (!PassesOneWay(metaA, indexA, indexB, -manifold.normal, manifold, deltaTime)
			|| !PassesOneWay(metaB, indexB, indexA, manifold.normal, manifold, deltaTime))
			return false;

		if (contactFilter == null)
			return true;

		ContactModification modification = MakeModification(indexA, manifold.shapeA, indexB, manifold.shapeB,
			manifold.normal, manifold.points[0].position);
		modification.friction = manifold.friction;
		modification.restitution = manifold.restitution;
		modification.tangentSpeed = manifold.tangentSpeed;
		contactFilter(ref modification);
		manifold.friction = Math.Max(modification.friction, 0.0f);
		manifold.restitution = Math.Max(modification.restitution, 0.0f);
		manifold.tangentSpeed = modification.tangentSpeed;
		return modification.enabled;
	}

	private ContactModification MakeModification(int indexA, int shapeA, int indexB, int shapeB, Vector2D normal, Vector2D point)
	{
		bool swap = storage.tokens[indexA] > storage.tokens[indexB];
		ContactModification modification = .();
		modification.bodyA = storage.tokens[swap ? indexB : indexA];
		modification.bodyB = storage.tokens[swap ? indexA : indexB];
		modification.colliderA = (int32)shapes.metas[swap ? shapeB : shapeA].colliderIndex;
		modification.colliderB = (int32)shapes.metas[swap ? shapeA : shapeB].colliderIndex;
		modification.normal = swap ? -normal : normal;
		modification.point = point;
		modification.tick = tickCount;
		modification.enabled = true;
		return modification;
	}

	private bool WithinOneWayArc(ShapeMeta platform, float rotation, Vector2D towardOther, out Vector2D direction)
	{
		direction = platform.oneWayDirection.Rotate(platform.localRotation + rotation);
		return Vector2D.Dot(towardOther, direction) >= platform.oneWayCos - 0.0001f;
	}

	// A contact solved last tick (it has warm-start data) only has to stay within
	// the arc. A new one must also be an approach and still shallow, so a body
	// already part way through does not get caught.
	private bool PassesOneWay(ShapeMeta platform, int platformIndex, int otherIndex, Vector2D towardOther,
		ContactManifold manifold, float deltaTime)
	{
		if (platform.oneWayDirection == .Zero)
			return true;

		Vector2D direction;
		if (!WithinOneWayArc(platform, storage.rotations[platformIndex], towardOther, out direction))
			return false;
		if (manifoldCache.ContainsKey(ContactManifold.ComputeCacheKey(manifold.pairKey, manifold.subKey)))
			return true;

		Vector2D point = manifold.points[0].position;
		float closing = Vector2D.Dot(VelocityAt(platformIndex, point) - VelocityAt(otherIndex, point), direction);
		return closing >= -OneWaySeparatingSpeed
			&& manifold.MaxPenetration <= OneWaySlop + Math.Max(closing, 0.0f) * deltaTime;
	}

	// Whether the continuous sweep may cut travel at this impact. A one-way
	// collider stops approaches to its solid face from outside or shallow overlap;
	// the filter is asked as for a discrete contact.
	private bool SweepStops(int indexA, int shapeA, int partA, int indexB, int shapeB, int partB, float time, out ContactModification modification)
	{
		modification = .();
		ShapeMeta metaA = shapes.metas[shapeA];
		ShapeMeta metaB = shapes.metas[shapeB];
		bool oneWayA = metaA.oneWayDirection != .Zero;
		bool oneWayB = metaB.oneWayDirection != .Zero;
		if (!oneWayA && !oneWayB && contactFilter == null)
		{
			FillContactMaterial(metaA, metaB, ref modification);
			return true;
		}

		CcdBody a = ccdBodies[indexA];
		CcdBody b = ccdBodies[indexB];
		ConvexProxy proxyA = default;
		ConvexProxy proxyB = default;
		Vector2D frontA, frontB;
		BuildShapeProxyAt(shapeA, partA, .Zero, a.startRotation, ref proxyA, out frontA);
		BuildShapeProxyAt(shapeB, partB, b.start - a.start, b.startRotation, ref proxyB, out frontB);
		Vector2D relative = a.motion.move - b.motion.move;
		ProxyDistance hit = ConvexDistance.Compute(&proxyA, relative * time, &proxyB);

		// Deep overlap lacks evidence that the path started on the solid side.
		if ((oneWayA || oneWayB) && ConvexDistance.Compute(&proxyA, .Zero, &proxyB).distance < -OneWaySlop)
			return false;

		Vector2D direction;
		if (oneWayA && (!WithinOneWayArc(metaA, a.startRotation, -hit.normal, out direction) || Vector2D.Dot(relative, direction) <= 0.0f))
			return false;
		if (oneWayB && (!WithinOneWayArc(metaB, b.startRotation, hit.normal, out direction) || Vector2D.Dot(relative, direction) >= 0.0f))
			return false;

		// Proxies are relative to A's start; B's motion up to the hit is added back.
		modification = MakeModification(indexA, shapeA, indexB, shapeB, hit.normal,
			a.start + hit.pointB + b.motion.move * time);
		return SweepFilter(metaA, metaB, ref modification);
	}

	private bool SweepFilter(ShapeMeta metaA, ShapeMeta metaB, ref ContactModification modification)
	{
		FillContactMaterial(metaA, metaB, ref modification);
		if (contactFilter != null)
			contactFilter(ref modification);
		return modification.enabled;
	}

	private static void FillContactMaterial(ShapeMeta metaA, ShapeMeta metaB, ref ContactModification modification)
	{
		modification.friction = CombineRules.Combine(metaA.friction, metaA.frictionCombine, metaB.friction, metaB.frictionCombine);
		modification.restitution = CombineRules.Combine(metaA.restitution, metaA.restitutionCombine, metaB.restitution, metaB.restitutionCombine);
		modification.tangentSpeed = metaA.surfaceSpeed + metaB.surfaceSpeed;
	}
}

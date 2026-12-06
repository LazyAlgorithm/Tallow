using System;
using System.Collections;
using Stampede2D.Bodies;

namespace Stampede2D.Collision;

// One solid contact resolved during the tick. Sensors are reported through
// SensorEvent instead, so consumers can apply gameplay effects without ever
// touching the solver. The manifold normal points from bodyB toward bodyA.
public struct ContactEvent
{
	public uint64 pairKey;
	public uint64 subKey;
	public BodyId bodyA;
	public BodyId bodyB;
	public Vector2D normal;
	public Vector2D point;
	public float penetration;
	public int pointCount;
	public uint32 color;
}

// One sensor overlap observed during the tick. A sensor pair is narrowphased
// like any other pair but never receives a velocity or position impulse, so the
// event buffer is the only observable result of the overlap.
public struct SensorEvent
{
	public uint64 pairKey;
	public uint64 subKey;
	public BodyId sensorBody;
	public BodyId otherBody;
	public Vector2D normal;
	public Vector2D point;
	public uint32 color;
}

// One contact point of the last step. bodyA's token is the lower one; normal
// points from bodyB toward bodyA; relativeVelocity is A minus B at the point,
// after the solve. Impulses (N*s) act on bodyA along normal and normal.Perp and
// are zero for sensors. Colliders are stable per-body indices.
public struct Contact2D
{
	public uint32 bodyA;
	public uint32 bodyB;
	public int32 colliderA;
	public int32 colliderB;
	public Vector2D point;
	public Vector2D normal;
	public float normalImpulse;
	public float tangentImpulse;
	public Vector2D relativeVelocity;
	public bool isSensor;
}

// Normal contact force (N) one collider pair exerted during the step, on bodyA.
public struct ContactForceEvent
{
	public uint32 bodyA;
	public uint32 bodyB;
	public int32 colliderA;
	public int32 colliderB;
	public Vector2D totalForce;
	public float totalForceMagnitude; // Sum of the per-point magnitudes
	public float maxForceMagnitude;
	public Vector2D maxForceDirection;
}

// A collider pair that began or ceased touching. bodyA's token is the lower one;
// tokens stay valid identifiers after the body is destroyed. removed marks a stop
// caused by a body or collider no longer existing.
public struct PairEvent
{
	public uint32 bodyA;
	public uint32 bodyB;
	public int32 colliderA;
	public int32 colliderB;
	public bool started;
	public bool removed;
	public bool isSensor;
}

// A touching collider pair carried between ticks, side A on the lower body slot.
// Ordered by identity; tokens follow from it and are not hashed.
[System.Reflect(.NonStaticFields)]
public struct PairState
{
	public uint32 slotA;
	public uint32 generationA;
	public int32 colliderA;
	public uint32 tokenA;
	public uint32 slotB;
	public uint32 generationB;
	public int32 colliderB;
	public uint32 tokenB;
	public bool isSensor;

	public static bool operator<(PairState a, PairState b)
	{
		if (a.slotA != b.slotA)
			return a.slotA < b.slotA;
		if (a.slotB != b.slotB)
			return a.slotB < b.slotB;
		if (a.generationA != b.generationA)
			return a.generationA < b.generationA;
		if (a.generationB != b.generationB)
			return a.generationB < b.generationB;
		if (a.colliderA != b.colliderA)
			return a.colliderA < b.colliderA;
		return a.colliderB < b.colliderB;
	}
}

// Reusable per-tick event lists owned by PhysicsWorld. Clear() keeps the
// capacity of both lists, so a steady-state Step() fills them without allocating.
public class PhysicsEventBuffer
{
	public List<ContactEvent> contactEvents = new .() ~ delete _;
	public List<SensorEvent> sensorEvents = new .() ~ delete _;
	public List<Contact2D> contacts = new .() ~ delete _;
	public List<ContactForceEvent> forceEvents = new .() ~ delete _;

	public List<PairEvent> pairEvents = new .() ~ delete _;

	public void Clear()
	{
		contactEvents.Clear();
		sensorEvents.Clear();
		contacts.Clear();
		forceEvents.Clear();
		pairEvents.Clear();
	}

	public void AddContact(ContactManifold manifold)
	{
		if (manifold.pointCount <= 0)
			return;

		int deepest = 0;
		for (int i = 1; i < manifold.pointCount; i++)
		{
			if (manifold.points[i].penetration > manifold.points[deepest].penetration)
				deepest = i;
		}

		ContactEvent contactEvent = .();
		contactEvent.pairKey = manifold.pairKey;
		contactEvent.subKey = manifold.subKey;
		contactEvent.bodyA = manifold.bodyA;
		contactEvent.bodyB = manifold.bodyB;
		contactEvent.normal = manifold.normal;
		contactEvent.point = manifold.points[deepest].position;
		contactEvent.penetration = manifold.points[deepest].penetration;
		contactEvent.pointCount = manifold.pointCount;
		contactEvent.color = manifold.color;
		contactEvents.Add(contactEvent);
	}

	public void AddSensor(ContactManifold manifold, BodyId sensorBody, BodyId otherBody)
	{
		if (manifold.pointCount <= 0)
			return;

		int deepest = 0;
		for (int i = 1; i < manifold.pointCount; i++)
		{
			if (manifold.points[i].penetration > manifold.points[deepest].penetration)
				deepest = i;
		}

		SensorEvent sensorEvent = .();
		sensorEvent.pairKey = manifold.pairKey;
		sensorEvent.subKey = manifold.subKey;
		sensorEvent.sensorBody = sensorBody;
		sensorEvent.otherBody = otherBody;
		sensorEvent.normal = manifold.normal;
		sensorEvent.point = manifold.points[deepest].position;
		sensorEvent.color = manifold.color;
		sensorEvents.Add(sensorEvent);
	}

	// Sum of the reusable list capacities, used by the zero-allocation check.
	public int GetBufferCapacity()
	{
		return contactEvents.Capacity + sensorEvents.Capacity + contacts.Capacity + forceEvents.Capacity + pairEvents.Capacity;
	}
}

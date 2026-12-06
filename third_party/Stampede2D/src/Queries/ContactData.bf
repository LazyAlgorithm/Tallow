using System;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Colliders;

namespace Stampede2D;

// Per-point contact data and contact force events of the last step. Both are
// derived output: never hashed or snapshotted, cleared by RestoreSnapshot, and
// (like contact events) silent for pairs with no awake body.
extension PhysicsWorld
{
	// Writes the first output.Length contacts and returns the total.
	public int Contacts(Span<Contact2D> output, bool includeSensors = false)
	{
		using (syncMonitor.Enter())
		{
			int total = 0;
			for (let contact in eventBuffer.contacts)
			{
				if (contact.isSensor && !includeSensors)
					continue;
				if (total < output.Length)
					output[total] = contact;
				total++;
			}
			return total;
		}
	}

	// Writes the first output.Length events and returns the total.
	public int ContactForceEvents(Span<ContactForceEvent> output)
	{
		using (syncMonitor.Enter())
		{
			for (int i = 0; i < Math.Min(eventBuffer.forceEvents.Count, output.Length); i++)
				output[i] = eventBuffer.forceEvents[i];
			return eventBuffer.forceEvents.Count;
		}
	}

	// A pair is reported when either collider opts in and the pair's total normal
	// force exceeds the lowest threshold among the colliders that opted in.
	public bool SetShapeContactEvents(ShapeId shapeId, bool reportContacts, float forceThreshold = 0.0f)
	{
		using (syncMonitor.Enter())
		{
			int metaIndex;
			if (!shapes.TryGetMeta(shapeId, out metaIndex) || !(forceThreshold >= 0.0f && forceThreshold < float.MaxValue))
				return CheckShapeSetting(false, shapeId);
			shapes.metas[metaIndex].reportContacts = reportContacts;
			shapes.metas[metaIndex].forceThreshold = forceThreshold;
			return true;
		}
	}

	private void RecordContacts(ContactManifold manifold)
	{
		int indexA;
		int indexB;
		if (!storage.TryGetIndex(manifold.bodyA, out indexA))
			return;
		if (!storage.TryGetIndex(manifold.bodyB, out indexB))
			return;

		bool swap = storage.tokens[indexA] > storage.tokens[indexB];
		int first = swap ? indexB : indexA;
		int second = swap ? indexA : indexB;

		Contact2D contact = .();
		contact.bodyA = storage.tokens[first];
		contact.bodyB = storage.tokens[second];
		contact.colliderA = (int32)shapes.metas[swap ? manifold.shapeB : manifold.shapeA].colliderIndex;
		contact.colliderB = (int32)shapes.metas[swap ? manifold.shapeA : manifold.shapeB].colliderIndex;
		contact.normal = swap ? -manifold.normal : manifold.normal;
		contact.isSensor = manifold.isSensor;

		for (int i = 0; i < manifold.pointCount; i++)
		{
			ContactPoint point = manifold.points[i];
			contact.point = point.position;
			// The tangent flips with the normal, so the scalars survive a swap.
			// Solver impulses are per substep.
			contact.normalImpulse = point.normalImpulse * solverTunables.subSteps;
			contact.tangentImpulse = point.tangentImpulse * solverTunables.subSteps;
			contact.relativeVelocity = VelocityAt(first, point.position) - VelocityAt(second, point.position);
			eventBuffer.contacts.Add(contact);
		}
	}

	private Vector2D VelocityAt(int index, Vector2D point)
	{
		return storage.velocities[index] + Vector2D.Cross(storage.angularVelocities[index], point - storage.Com(index));
	}

	// Called after impulses are published into stepManifolds.
	private void RecordSolidContacts(float deltaTime)
	{
		for (int i = 0; i < stepManifolds.Count; i++)
		{
			if (!stepManifolds[i].IsUntouched)
				RecordContacts(stepManifolds[i]);
		}

		if (deltaTime <= 0.0f)
			return;

		// A chain's segment manifolds are consecutive and make one event.
		int start = 0;
		while (start < stepManifolds.Count)
		{
			var head = ref stepManifolds[start];
			int first = start;
			int end = start + 1;
			while (end < stepManifolds.Count && stepManifolds[end].shapeA == head.shapeA && stepManifolds[end].shapeB == head.shapeB)
				end++;
			start = end;

			ShapeMeta metaA = shapes.metas[head.shapeA];
			ShapeMeta metaB = shapes.metas[head.shapeB];
			if (!metaA.reportContacts && !metaB.reportContacts)
				continue;
			float impulseSum = 0.0f;
			float impulseMax = 0.0f;
			Vector2D total = .Zero;
			Vector2D maxDirection = .Zero;
			for (int index = first; index < end; index++)
			{
				var manifold = ref stepManifolds[index];
				for (int i = 0; i < manifold.pointCount; i++)
				{
					float impulse = manifold.points[i].normalImpulse * solverTunables.subSteps;
					total += manifold.normal * impulse;
					impulseSum += impulse;
					if (impulse > impulseMax)
					{
						impulseMax = impulse;
						maxDirection = manifold.normal;
					}
				}
			}

			float threshold = float.MaxValue;
			if (metaA.reportContacts)
				threshold = metaA.forceThreshold;
			if (metaB.reportContacts)
				threshold = Math.Min(threshold, metaB.forceThreshold);
			if (head.IsUntouched && impulseSum == 0.0f)
				continue;
			if (impulseSum / deltaTime <= threshold)
				continue;

			int indexA;
			int indexB;
			if (!storage.TryGetIndex(head.bodyA, out indexA))
				continue;
			if (!storage.TryGetIndex(head.bodyB, out indexB))
				continue;
			bool swap = storage.tokens[indexA] > storage.tokens[indexB];
			float sign = swap ? -1.0f : 1.0f;

			ContactForceEvent event = .();
			event.bodyA = storage.tokens[swap ? indexB : indexA];
			event.bodyB = storage.tokens[swap ? indexA : indexB];
			event.colliderA = (int32)(swap ? metaB : metaA).colliderIndex;
			event.colliderB = (int32)(swap ? metaA : metaB).colliderIndex;
			event.totalForce = total * (sign / deltaTime);
			event.totalForceMagnitude = impulseSum / deltaTime;
			event.maxForceMagnitude = impulseMax / deltaTime;
			event.maxForceDirection = maxDirection * sign;
			eventBuffer.forceEvents.Add(event);
		}
	}
}

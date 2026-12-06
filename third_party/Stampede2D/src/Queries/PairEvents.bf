using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// Pair transitions. The touching collider pairs are carried from tick to tick
// (snapshotted and hashed); each Step and RefreshContacts diffs the narrowphase
// result against them. A pair the broadphase skips because nothing in it is
// awake stays touching. A fast body that enters and leaves a sensor within one
// tick gives a start and a stop (found by the continuous sweep, so under its
// rules).
extension PhysicsWorld
{
	private struct SweptSensor
	{
		public PairState pair;
		public double time;
		public int shapeA; // On the sweeping body
		public int shapeB;

		public static bool operator<(SweptSensor a, SweptSensor b) => a.pair < b.pair;
	}

	private List<PairState> pairStates = new .() ~ delete _; // Sorted
	private List<PairState> nextPairStates = new .() ~ delete _;
	private List<PairState> observedPairs = new .() ~ delete _;
	private List<SweptSensor> sweptSensors = new .() ~ delete _;

	// Transitions of the last Step plus any RefreshContacts since; reading does
	// not consume them. Writes the first output.Length and returns the total.
	public int PairEvents(Span<PairEvent> output)
	{
		using (syncMonitor.Enter())
		{
			for (int i = 0; i < Math.Min(eventBuffer.pairEvents.Count, output.Length); i++)
				output[i] = eventBuffer.pairEvents[i];
			return eventBuffer.pairEvents.Count;
		}
	}

	// Whether any collider pair of the two bodies (by token, either order) with
	// this sensor flag is currently carried as touching.
	public bool PairTouching(uint32 bodyA, uint32 bodyB, bool sensor)
	{
		using (syncMonitor.Enter())
		{
			for (let pair in pairStates)
			{
				if (pair.isSensor == sensor && ((pair.tokenA == bodyA && pair.tokenB == bodyB)
					|| (pair.tokenA == bodyB && pair.tokenB == bodyA)))
					return true;
			}
			return false;
		}
	}

	private PairState MakePair(int indexA, int shapeA, int indexB, int shapeB, bool isSensor)
	{
		bool swap = indexA > indexB;
		int low = swap ? indexB : indexA;
		int high = swap ? indexA : indexB;

		PairState pair = .();
		pair.slotA = (uint32)low;
		pair.generationA = storage.generations[low];
		pair.colliderA = (int32)shapes.metas[swap ? shapeB : shapeA].colliderIndex;
		pair.tokenA = storage.tokens[low];
		pair.slotB = (uint32)high;
		pair.generationB = storage.generations[high];
		pair.colliderB = (int32)shapes.metas[swap ? shapeA : shapeB].colliderIndex;
		pair.tokenB = storage.tokens[high];
		pair.isSensor = isSensor;
		return pair;
	}

	// Diffs workerManifolds against the carried pairs. awakeAtMerge must describe
	// the bodies as the broadphase saw them.
	private void UpdatePairStates(int sliceCount)
	{
		observedPairs.Clear();
		for (int slice = 0; slice < sliceCount; slice++)
		{
			for (let manifold in workerManifolds[slice])
			{
				int indexA;
				int indexB;
				if (manifold.pointCount > 0 && !manifold.IsSpeculative && storage.TryGetIndex(manifold.bodyA, out indexA) && storage.TryGetIndex(manifold.bodyB, out indexB))
					observedPairs.Add(MakePair(indexA, manifold.shapeA, indexB, manifold.shapeB, manifold.isSensor));
			}
		}
		// Manifolds arrive in pair-key order, which is often already this order.
		for (int i = 1; i < observedPairs.Count; i++)
		{
			if (observedPairs[i] < observedPairs[i - 1])
			{
				BroadphaseTree.HeapSort<PairState>(observedPairs);
				break;
			}
		}

		nextPairStates.Clear();
		int old = 0;
		int seen = 0;
		while (old < pairStates.Count || seen < observedPairs.Count)
		{
			// Chain segments repeat their collider pair.
			if (seen > 0 && seen < observedPairs.Count && !(observedPairs[seen - 1] < observedPairs[seen]))
			{
				seen++;
				continue;
			}

			if (seen >= observedPairs.Count || (old < pairStates.Count && pairStates[old] < observedPairs[seen]))
			{
				PairState gone = pairStates[old++];
				bool removed = !PairExists(gone);
				if (!removed && StaysUnexamined(gone))
					nextPairStates.Add(gone);
				else
					AddPairEvent(gone, false, removed);
				continue;
			}

			PairState current = observedPairs[seen++];
			if (old >= pairStates.Count || current < pairStates[old])
				AddPairEvent(current, true, false);
			else if (pairStates[old++].isSensor != current.isSensor)
			{
				AddPairEvent(pairStates[old - 1], false, false);
				AddPairEvent(current, true, false);
			}
			nextPairStates.Add(current);
		}
		Swap!(pairStates, nextPairStates);
	}

	private bool PairExists(PairState pair)
	{
		return BodyColliderExists(pair.slotA, pair.generationA, pair.colliderA)
			&& BodyColliderExists(pair.slotB, pair.generationB, pair.colliderB);
	}

	private bool BodyColliderExists(uint32 slot, uint32 generation, int32 collider)
	{
		int index = (int)slot;
		return index < storage.generations.Count && storage.active[index] && storage.generations[index] == generation
			&& shapes.FindCollider(index, collider).IsValid;
	}

	// Both sides asleep or fixed (but not both fixed): the broadphase did not look.
	private bool StaysUnexamined(PairState pair)
	{
		int a = (int)pair.slotA;
		int b = (int)pair.slotB;
		return !awakeAtMerge[a] && !awakeAtMerge[b] && !NeverCollide(storage, a, b, reportFixedPairs)
			&& storage.bodyAABBs[a].Expanded(PhysicsSettings.BroadphaseMargin).Overlaps(storage.bodyAABBs[b]);
	}

	private void AddPairEvent(PairState pair, bool started, bool removed)
	{
		bool swap = pair.tokenA > pair.tokenB;
		PairEvent event = .();
		event.bodyA = swap ? pair.tokenB : pair.tokenA;
		event.bodyB = swap ? pair.tokenA : pair.tokenB;
		event.colliderA = swap ? pair.colliderB : pair.colliderA;
		event.colliderB = swap ? pair.colliderA : pair.colliderB;
		event.started = started;
		event.removed = removed;
		event.isSensor = pair.isSensor;
		eventBuffer.pairEvents.Add(event);
	}

	// Notes a sensor collider pair the sweep enters from outside; whether it also
	// leaves is decided once every body's travel has been cut.
	private void SweepSensorPair(int indexA, int shapeA, int indexB, int shapeB, float halfWidthA)
	{
		CcdBody a = ccdBodies[indexA];
		CcdBody b = ccdBodies[indexB];
		float first = float.MaxValue;
		ConvexProxy proxyA = default;
		ConvexProxy proxyB = default;
		Vector2D frontA, frontB;
		for (int partA = 0; partA < PartCount(shapeA); partA++)
		{
			for (int partB = 0; partB < PartCount(shapeB); partB++)
			{
				BuildShapeProxyAt(shapeA, partA, .Zero, a.startRotation, ref proxyA, out frontA);
				BuildShapeProxyAt(shapeB, partB, b.start - a.start, b.startRotation, ref proxyB, out frontB);
				if (ConvexDistance.Compute(&proxyA, .Zero, &proxyB).distance <= 0.0f)
					return;

				float time;
				// The distance test rejects an unconverged near miss.
				if (TimeOfImpact(shapeA, partA, a, shapeB, partB, b, halfWidthA, true, out time, let confirmed)
					&& ConvexDistance.Compute(&proxyA, (a.motion.move - b.motion.move) * time, &proxyB).distance <= 0.0f)
					first = Math.Min(first, time);
			}
		}
		if (first == float.MaxValue)
			return;

		NoteSweptSensor(MakePair(indexA, shapeA, indexB, shapeB, true), shapeA, shapeB, first);
	}

	private void NoteSweptSensor(PairState pair, int shapeA, int shapeB, double time)
	{
		SweptSensor swept = .();
		swept.pair = pair;
		swept.time = time;
		swept.shapeA = shapeA;
		swept.shapeB = shapeB;
		sweptSensors.Add(swept);
	}

	private void KeepSweptSensorPrefix(int first, double time)
	{
		int next = first;
		for (int i = first; i < sweptSensors.Count; i++)
		{
			if (sweptSensors[i].time <= time)
				sweptSensors[next++] = sweptSensors[i];
		}
		if (next < sweptSensors.Count)
			sweptSensors.RemoveRange(next, sweptSensors.Count - next);
	}

	// After all reachable trajectory segments: pairs reached before either body stopped, and left
	// again at the final positions, report a start and a stop.
	private void EmitSweptSensors()
	{
		BroadphaseTree.HeapSort<SweptSensor>(sweptSensors);
		// Both bodies of a dynamic pair may have swept it.
		PairState last = default;
		bool hasLast = false;
		for (let swept in sweptSensors)
		{
			if (hasLast && !(last < swept.pair))
				continue;

			int indexA = shapes.metas[swept.shapeA].bodyIndex;
			int indexB = shapes.metas[swept.shapeB].bodyIndex;
			if (IsCarried(swept.pair) || StillOverlaps(indexA, swept.shapeA, indexB, swept.shapeB))
				continue;

			last = swept.pair;
			hasLast = true;
			AddPairEvent(swept.pair, true, false);
			AddPairEvent(swept.pair, false, false);
		}
		sweptSensors.Clear();
	}

	private bool IsCarried(PairState pair)
	{
		int low = 0;
		int high = pairStates.Count;
		while (low < high)
		{
			int middle = (low + high) / 2;
			if (pairStates[middle] < pair)
				low = middle + 1;
			else
				high = middle;
		}
		return low < pairStates.Count && !(pair < pairStates[low]);
	}

	private bool StillOverlaps(int indexA, int shapeA, int indexB, int shapeB)
	{
		return SweepShapesOverlap(shapeA, storage.positions[indexA], storage.rotations[indexA],
			shapeB, storage.positions[indexB], storage.rotations[indexB]);
	}

	private bool SweepShapesOverlap(int shapeA, Vector2D positionA, float angleA, int shapeB, Vector2D positionB, float angleB)
	{
		Vector2D relative = positionB - positionA;
		ConvexProxy proxyA = default;
		ConvexProxy proxyB = default;
		for (int partA = 0; partA < PartCount(shapeA); partA++)
		{
			BuildShapeProxyAt(shapeA, partA, .Zero, angleA, ref proxyA, let frontA);
			for (int partB = 0; partB < PartCount(shapeB); partB++)
			{
				BuildShapeProxyAt(shapeB, partB, relative, angleB, ref proxyB, let frontB);
				if (ConvexDistance.Compute(&proxyA, .Zero, &proxyB).distance <= 0.0f)
					return true;
			}
		}
		return false;
	}
}

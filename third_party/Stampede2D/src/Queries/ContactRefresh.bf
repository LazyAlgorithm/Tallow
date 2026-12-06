using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// Contact queries and refresh between steps, plus the teleport that needs them.
extension PhysicsWorld
{
	// Scratch, reused so none of this allocates once warm.
	private HashSet<uint64> knownContacts = new .() ~ delete _;
	private HashSet<uint64> knownSensors = new .() ~ delete _;
	private List<ContactManifold> probeManifolds = new .() ~ delete _;
	private List<uint32> probeTokens = new .() ~ delete _;

	// Brings query AABBs and the tree up to the current poses now, instead of on
	// the next query. No integration; queued commands and events are untouched.
	public void PrepareQueries()
	{
		using (syncMonitor.Enter())
		{
			queryTreeStale = true;
			SyncQueryTree();
		}
	}

	// Reruns broadphase and narrowphase on the current poses without integrating
	// or solving, appends contact and sensor events for collider pairs the buffers
	// do not hold yet and pair events for transitions (so a second call adds
	// nothing). Only the carried pair state changes among hashed data. False before the first step or while a new body awaits one.
	// As in Step, pairs with no awake body are not reported.
	public bool RefreshContacts()
	{
		using (syncMonitor.Enter())
		{
			if (tickCount == 0 || storage.hasNewBodies)
				return false;

			storage.UpdateAABBs();
			treeBroadphase.Update(storage, joints);
			queryTreeStale = true;
			int sliceCount = RunNarrowphase();
			CaptureAwake();
			UpdatePairStates(sliceCount);

			knownContacts.Clear();
			for (let event in eventBuffer.contactEvents)
				knownContacts.Add(ContactManifold.ComputeCacheKey(event.pairKey, event.subKey));
			knownSensors.Clear();
			for (let event in eventBuffer.sensorEvents)
				knownSensors.Add(ContactManifold.ComputeCacheKey(event.pairKey, event.subKey));

			for (int slice = 0; slice < sliceCount; slice++)
			{
				for (var manifold in workerManifolds[slice])
				{
					if (manifold.pointCount <= 0)
						continue;

					uint64 key = ContactManifold.ComputeCacheKey(manifold.pairKey, manifold.subKey);
					if (manifold.isSensor)
					{
						if (knownSensors.Add(key))
							RecordSensorEvent(manifold);
					}
					else if (ModifyContact(ref manifold, fixedDeltaTime) && knownContacts.Add(key))
					{
						eventBuffer.AddContact(manifold);
						RecordContacts(manifold);
					}
				}
			}
			return true;
		}
	}

	// Tokens of the bodies in solid (non-sensor) contact with this one at the
	// current poses, ascending, one per body. Sleeping bodies are included.
	// Writes the first peers.Length and returns the total, or -1 for a stale or
	// foreign token.
	public int ProbeBodyContacts(uint32 body, Span<uint32> peers)
	{
		using (syncMonitor.Enter())
		{
			BodyId id;
			if (!TryGetBodyId(body, out id))
				return InvalidQuery();

			queryCount++;
			SyncQueryTree();
			int index = (int)id.index;
			if (storage.colliderTypes[index] == .None || storage.flags[index].HasFlag(.OutOfWorld))
				return 0;

			probeTokens.Clear();
			treeBroadphase.QueryAABB(storage.bodyAABBs[index].Expanded(PhysicsSettings.BroadphaseMargin), queryCandidates);
			for (int other in queryCandidates)
			{
				if (other == index || NeverCollide(storage, index, other, reportFixedPairs)
					|| joints.SuppressesContact(index, other))
					continue;

				probeManifolds.Clear();
				CollisionDetector.DetectAll(storage, id, storage.GetId(other), probeManifolds);
				for (let manifold in probeManifolds)
				{
					if (manifold.pointCount > 0 && !manifold.isSensor)
					{
						probeTokens.Add(storage.tokens[other]);
						break;
					}
				}
			}

			BroadphaseTree.HeapSort<uint32>(probeTokens);
			for (int i = 0; i < Math.Min(probeTokens.Count, peers.Length); i++)
				peers[i] = probeTokens[i];
			return probeTokens.Count;
		}
	}

	private void TeleportBody(BodyId id, Vector2D position, float rotation)
	{
		int index;
		if (!storage.TryGetIndex(id, out index))
			return;

		// Whatever slept against the old pose must not stay asleep in mid-air.
		AABB old = storage.ComputeAABB(index).Expanded(PhysicsSettings.BroadphaseMargin);
		for (int other = 0; other < storage.generations.Count; other++)
		{
			if (storage.active[other] && storage.IsSleeping(other) && storage.ComputeAABB(other).Overlaps(old))
				storage.WakeBody(other);
		}

		float turn = rotation - storage.rotations[index];
		storage.SetPosition(id, position);
		storage.SetRotation(id, rotation);
		ReanchorJoints(index, turn);
		// A standing target would drag the body straight back.
		if (storage.hasTargets[index])
		{
			storage.targetPositions[index] = position;
			storage.targetRotations[index] = rotation;
			storage.extras[index].targetDelay = 0;
		}
		storage.WakeBody(index);
		storage.bodyAABBs[index] = storage.ComputeAABB(index);
		queryTreeStale = true;

		// Impulses cached at the old pose must not warm-start contacts at the new one.
		int write = 0;
		for (int read = 0; read < warmStartImpulses.Count; read++)
		{
			uint64 pairKey = warmStartImpulses[read].pairKey;
			if (BroadphaseTree.PairLowIndex(pairKey) != index && BroadphaseTree.PairHighIndex(pairKey) != index)
				warmStartImpulses[write++] = warmStartImpulses[read];
		}
		if (write < warmStartImpulses.Count)
		{
			warmStartImpulses.Count = write;
			RebuildManifoldCache();
		}
	}
}

using System;
using System.Collections;
using Stampede2D;
using Stampede2D.Collision;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	struct ContactKey : IHashable, IEquatable<ContactKey>
	{
		public uint32 bodyA, bodyB, colliderA, colliderB;
		public bool sensor;
		public int GetHashCode() => (int)((((bodyA * 31 + bodyB) * 31 + colliderA) * 31 + colliderB) * 2) ^ (sensor ? 1 : 0);
		public bool Equals(ContactKey other) => bodyA == other.bodyA && bodyB == other.bodyB &&
			colliderA == other.colliderA && colliderB == other.colliderB && sensor == other.sensor;
	}

	Dictionary<ContactKey, PhysicsContact2D> mContactSummaries = new .() ~ delete _;
	Dictionary<ContactKey, PhysicsContact2D> mDetectedContacts = new .() ~ delete _;
	List<PhysicsContact2D> mPublishedContacts = new .() ~ delete _;
	List<Contact2D> mContactPoints = new .() ~ delete _;
	List<PairEvent> mPairEventBuffer = new .() ~ delete _;
	HashSet<uint32> mStaticContactInsertions = new .() ~ delete _;

	public override int32 Contacts(Span<PhysicsContact2D> output)
	{
		int32 total = 0;
		for (let c in mPublishedContacts)
		{
			if (!LiveCollider(c.bodyA, c.colliderA) || !LiveCollider(c.bodyB, c.colliderB)) continue;
			if (total < output.Length) output[total] = c;
			total++;
		}
		return total;
	}

	public override int32 PairEvents(Span<PhysicsPairEvent2D> output)
	{
		mPairEventBuffer.Count = output.Length;
		let total = mWorld.PairEvents(.(mPairEventBuffer.Ptr, mPairEventBuffer.Count));
		for (int i < Math.Min(total, output.Length))
		{
			let e = mPairEventBuffer[i];
			// The host event ABI carries body IDs only. Keep every collider-pair
			// transition, even when two transitions map to identical host records.
			output[i] = .() { bodyA = e.bodyA, bodyB = e.bodyB, started = e.started ? 1 : 0,
				sensor = e.isSensor ? 1 : 0, removed = e.removed ? 1 : 0 };
		}
		return (.)total;
	}

	public override bool PairTouching(uint32 a, uint32 b, bool sensor)
	{
		if (a == b || Find(a) == null || Find(b) == null) return false;
		let first = Math.Min(a, b), second = Math.Max(a, b);
		for (let c in mPublishedContacts)
			if (c.bodyA == first && c.bodyB == second && (c.sensor != 0) == sensor &&
				LiveCollider(first, c.colliderA) && LiveCollider(second, c.colliderB)) return true;
		return false;
	}

	bool LiveCollider(uint32 body, uint32 index) =>
		TryCollider(body, index, ?, let collider) && !collider.reserved && mWorld.IsShapeValid(collider.shape);

	// A static body cannot wake itself. Refresh and Step would both skip its
	// sleeping peers, including sensors, after an edit to the static body.
	void WakeSleepingContacts(Body body)
	{
		if (!IsMotion(body, .Static)) return;
		mWorld.[Friend]SyncQueryTree();
		let storage = mWorld.[Friend]storage;
		let candidates = scope List<int>();
		let manifolds = scope List<ContactManifold>();
		mWorld.[Friend]treeBroadphase.QueryAABB(mWorld.GetBodyAABB(body.id), candidates);
		for (let slot in candidates)
		{
			if (!storage.IsSleeping(slot) || mWorld.[Friend]joints.SuppressesContact((int)body.id.index, slot)) continue;
			let peer = storage.GetId(slot);
			if (mWorld.TryGetContacts(body.id, peer, manifolds) > 0) mWorld.WakeBody(peer);
		}
	}

	void WakeInsertedContactPeers()
	{
		if (mStaticContactInsertions.Count == 0) return;
		let storage = mWorld.[Friend]storage;
		for (let slot in storage.MovingSlots)
		{
			if (!storage.IsSleeping(slot)) continue;
			for (let token in mStaticContactInsertions)
				if (let body = Find(token)) WakeSleepingContacts(body);
			break;
		}
		mStaticContactInsertions.Clear();
	}

	public override int32 ProbeBodyContacts(uint32 body, Span<PhysicsContactPeer2D> peers)
	{
		if (Find(body) == null) return -1;
		int32 total = 0;
		uint32 previous = 0;
		// The published solid pairs are sorted by (bodyA, bodyB). For one
		// endpoint this gives ascending peer IDs, including carried sleepers.
		for (let contact in mPublishedContacts)
		{
			if (contact.sensor != 0) break;
			let peer = contact.bodyA == body ? contact.bodyB : contact.bodyB == body ? contact.bodyA : 0;
			if (peer == 0 || peer == previous ||
				!LiveCollider(contact.bodyA, contact.colliderA) || !LiveCollider(contact.bodyB, contact.colliderB))
				continue;
			if (total < peers.Length) peers[total].body = peer;
			previous = peer;
			total++;
		}
		return total;
	}

	public override bool RefreshContacts()
	{
		if (mInsertPending || !mWorld.RefreshContacts()) return false;

		mDetectedContacts.Clear();
		// Stampede's public point stream is append-only across refreshes. Read
		// this refresh's narrow phase so stays use current contact geometry.
		let slices = mWorld.[Friend]ComputeSliceCount(mWorld.[Friend]treeBroadphase.pairs.Count);
		for (int slice < slices)
		{
			for (let manifold in mWorld.[Friend]workerManifolds[slice])
			{
				if (manifold.isSensor || manifold.pointCount == 0) continue;
				let tokenA = mWorld.GetBodyToken(manifold.bodyA);
				let tokenB = mWorld.GetBodyToken(manifold.bodyB);
				let shapes = mWorld.[Friend]shapes;
				let colliderA = shapes.metas[manifold.shapeA].colliderIndex;
				let colliderB = shapes.metas[manifold.shapeB].colliderIndex;
				let key = OrderedContactKey(tokenA, tokenB, (.)colliderA, (.)colliderB, false);
				if (mDetectedContacts.ContainsKey(key)) continue;
				let normal = tokenA < tokenB ? -manifold.normal : manifold.normal;
				let point = manifold.contactPoint;
				mDetectedContacts[key] = .() { bodyA = key.bodyA, bodyB = key.bodyB,
					colliderA = key.colliderA, colliderB = key.colliderB,
					point = .(point.x, point.y), normal = .(normal.x, normal.y) };
			}
		}
		PublishContacts(true);
		return true;
	}

	void PublishStepContacts()
	{
		mDetectedContacts.Clear();
		mContactPoints.Count = mWorld.Contacts(default(Span<Contact2D>));
		mWorld.Contacts(.(mContactPoints.Ptr, mContactPoints.Count));
		for (let point in mContactPoints)
		{
			ContactKey key = .() { bodyA = point.bodyA, bodyB = point.bodyB,
				colliderA = (.)point.colliderA, colliderB = (.)point.colliderB };
			if (mDetectedContacts.TryGetValue(key, var summary))
				summary.impulse += point.normalImpulse;
			else
				summary = .() { bodyA = key.bodyA, bodyB = key.bodyB,
					colliderA = key.colliderA, colliderB = key.colliderB,
					point = .(point.point.x, point.point.y), normal = .(-point.normal.x, -point.normal.y),
					impulse = point.normalImpulse };
			mDetectedContacts[key] = summary;
		}
		PublishContacts(false);
	}

	void PublishContacts(bool refresh)
	{
		mPublishedContacts.Clear();
		for (let pair in mWorld.[Friend]pairStates)
		{
			let key = OrderedContactKey(pair.tokenA, pair.tokenB, (.)pair.colliderA, (.)pair.colliderB, pair.isSensor);
			let hadContact = mContactSummaries.TryGetValue(key, let previous);
			PhysicsContact2D summary = default;
			if (key.sensor)
				summary = .() { bodyA = key.bodyA, bodyB = key.bodyB,
					colliderA = key.colliderA, colliderB = key.colliderB, sensor = 1 };
			else if (!mDetectedContacts.TryGetValue(key, out summary))
			{
				// Sleeping pairs retain their last geometry. An unsolved tick has zero impulse.
				if (!hadContact) continue;
				summary = previous;
				if (!refresh) summary.impulse = 0;
			}
			else if (refresh && hadContact)
				summary.impulse = previous.impulse;
			mPublishedContacts.Add(summary);
		}
		mContactSummaries.Clear();
		for (let c in mPublishedContacts)
			mContactSummaries[.() { bodyA = c.bodyA, bodyB = c.bodyB,
				colliderA = c.colliderA, colliderB = c.colliderB, sensor = c.sensor != 0 }] = c;
		SortContacts();
	}

	void SortContacts()
	{
		mPublishedContacts.Sort(scope (a, b) => {
			if (a.sensor != b.sensor) return a.sensor < b.sensor ? -1 : 1;
			if (a.bodyA != b.bodyA) return a.bodyA < b.bodyA ? -1 : 1;
			if (a.bodyB != b.bodyB) return a.bodyB < b.bodyB ? -1 : 1;
			if (a.colliderA != b.colliderA) return a.colliderA < b.colliderA ? -1 : 1;
			return a.colliderB < b.colliderB ? -1 : a.colliderB > b.colliderB ? 1 : 0;
		});
	}

	static ContactKey OrderedContactKey(uint32 a, uint32 b, uint32 colliderA, uint32 colliderB, bool sensor)
	{
		if (a < b) return .() { bodyA = a, bodyB = b, colliderA = colliderA, colliderB = colliderB, sensor = sensor };
		return .() { bodyA = b, bodyB = a, colliderA = colliderB, colliderB = colliderA, sensor = sensor };
	}
}

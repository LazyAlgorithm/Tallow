using System;
using System.Collections;

namespace Tallow;

enum PhysicsRigidContactError { None, InvalidTick, ReadFailed, InvalidEvent }

/// Existing 3D event payload plus explicit geometry provenance. A transient CCD
/// event or an Exit has no endpoint manifold; zero values are not measured hits.
struct PhysicsRigidContactRecord
{
	public PhysicsContactEvent contact;
	public bool hasEndpoint;
}

/// Internal geometric reconciliation for all 3D rigid bodies. Construct one
/// per backend world and enable its ordered stream before the first solve.
/// Capture once after the final follower move, excluding structural mutations
/// throughout the reads. Bodies may have been destroyed since the solve:
/// the provider stream retains their full identities. This class neither
/// steps/wakes bodies nor dispatches callbacks.
///
/// Boundary policy: a pair present at both tick boundaries emits one Stay.
/// Jolt's cache eviction/rebuild callbacks cannot distinguish a true intra-tick
/// separation from sleep, so they must not manufacture Exit/Enter for that pair.
/// For all other pairs preserve ordered starts/stops (including CCD), then diff
/// against final geometry. Exact intra-tick recontact for boundary-persistent
/// pairs requires richer provider provenance and is deliberately not inferred.
///
/// Geometry bypasses listener validation and material overrides. The shared-pose
/// coordinator installs it for coordinated scenes now that sleeper activation
/// (3D follower peers and planar sleepers) and this policy are in place: the
/// engine installs no rigid contact-validation override, and material combine is
/// applied only by the narrow phase, so a pair discovered by the post-solve
/// follower refresh takes no response during this tick by design (one-tick
/// follower influence) and the next integrate phase sees it at tick-start poses
/// and applies its materials normally. Trigger eligibility matches the gameplay
/// collector: static-static pairs never reach the geometric probe, and two
/// sensors produce no solver contacts. Providers must enumerate native-created
/// rigid bodies as well.
class PhysicsRigidContacts
{
	struct Key : IHashable, IEquatable<Key>
	{
		public uint32 a, b;
		public uint64 objectA, objectB;
		public int32 sensor;
		public int GetHashCode() => (int)(a * 31 + b) ^ (int)(objectA ^ (objectA >> 32) ^ objectB ^ (objectB >> 32)) ^ sensor;
		public bool Equals(Key other) => a == other.a && b == other.b &&
			objectA == other.objectA && objectB == other.objectB && sensor == other.sensor;
	}

	PhysicsBackendWorld mPhysics; // Borrowed; owner must Clear/drop us before disposing it.
	Dictionary<Key, PhysicsBodyContact> mPairs = new .() ~ delete _;
	List<PhysicsRigidContactRecord> mRecords = new .() ~ delete _;
	List<PhysicsBodyContact> mContacts = new .() ~ delete _;
	List<PhysicsRigidPairEvent> mEvents = new .() ~ delete _;
	List<uint32> mBodies = new .() ~ delete _;
	uint64 mTick;

	public this(PhysicsBackendWorld physics) { mPhysics = physics; }
	public uint64 Tick => mTick;
	public int PairCount => mPairs.Count;
	public int RecordCount => mRecords.Count;
	/// By-value record, valid even when the next Capture replaces internal buffers.
	public PhysicsRigidContactRecord RecordAt(int index) => mRecords[index];

	static Key Pair(uint32 a, uint32 b, uint64 objectA, uint64 objectB, int32 sensor)
	{
		if (a <= b) return .() { a = a, b = b, objectA = objectA, objectB = objectB, sensor = sensor };
		return .() { a = b, b = a, objectA = objectB, objectB = objectA, sensor = sensor };
	}
	static Key Pair(PhysicsBodyContact c) => Pair(c.bodyA,c.bodyB,c.objectA,c.objectB,c.sensor);
	static Key Pair(PhysicsRigidPairEvent e) => Pair(e.bodyA,e.bodyB,e.objectA,e.objectB,e.sensor);
	static PhysicsBodyContact Canonical(PhysicsBodyContact c)
	{
		var c;
		if (c.bodyA > c.bodyB)
		{
			Swap!(c.bodyA,c.bodyB); Swap!(c.objectA,c.objectB);
			c.normal = -c.normal;
		}
		return c;
	}

	/// A failed read or repeated/out-of-order tick preserves all published state.
	/// Only call after a successful solve. Clear after backend Clear/restore/rebuild;
	/// tick zero is reserved for reset. Provider events are world-local lifecycle
	/// records, not references to currently live bodies. Validate their shape,
	/// but never discard a transient merely because both endpoints were removed.
	public PhysicsRigidContactError Capture(uint64 tick)
	{
		if (tick == 0 || tick <= mTick) return .InvalidTick;
		if (mPhysics == null) return .ReadFailed;
		let count = mPhysics.RigidPairEvents(.());
		if (count < 0) return .ReadFailed;
		mEvents.Resize(count);
		if (mPhysics.RigidPairEvents(.(mEvents.Ptr,mEvents.Count)) != count ||
			!mPhysics.ProbeRigidContacts(mContacts,mBodies)) return .ReadFailed;
		for (let event in mEvents)
			if (event.bodyA == uint32.MaxValue || event.bodyB == uint32.MaxValue || event.bodyA == event.bodyB ||
				(event.started != 0 && event.started != 1) || (event.sensor != 0 && event.sensor != 1))
				return .InvalidEvent;
		Publish(tick,.(mContacts.Ptr,mContacts.Count),.(mEvents.Ptr,mEvents.Count));
		return .None;
	}

	void Emit(Key key, int32 kind, Dictionary<Key, PhysicsBodyContact> endpoints)
	{
		PhysicsRigidContactRecord record = .();
		record.contact = .() { bodyA = key.a, bodyB = key.b, objectA = key.objectA,
			objectB = key.objectB, sensor = key.sensor, kind = kind };
		// Exit never borrows a new endpoint's manifold, even if the pair reenters.
		if (kind != 1 && endpoints.TryGetValue(key, let endpoint))
		{
			record.hasEndpoint = true;
			record.contact.point = endpoint.point; record.contact.normal = endpoint.normal;
			record.contact.speed = endpoint.speed;
		}
		mRecords.Add(record);
	}

	static void SortedKeys<T>(Dictionary<Key,T> dictionary, List<Key> keys)
	{
		for (let (key,value) in dictionary) keys.Add(key);
		keys.Sort(scope (a,b) => a.a != b.a ? (a.a < b.a ? -1 : 1) :
			a.b != b.b ? (a.b < b.b ? -1 : 1) :
			a.objectA != b.objectA ? (a.objectA < b.objectA ? -1 : 1) :
			a.objectB != b.objectB ? (a.objectB < b.objectB ? -1 : 1) : a.sensor <=> b.sensor);
	}

	/// Internal seam for deterministic snapshot conformance. Complete endpoint set,
	/// canonical full-generation body IDs and world-local object identities required.
	void Publish(uint64 tick, Span<PhysicsBodyContact> contacts, Span<PhysicsRigidPairEvent> events)
	{
		let endpoints = scope Dictionary<Key,PhysicsBodyContact>();
		for (let contact in contacts)
		{
			let key = Pair(contact);
			// Reciprocal probes and compound manifolds represent one rigid pair.
			if (!endpoints.ContainsKey(key)) endpoints[key] = Canonical(contact);
		}
		let persistent = scope HashSet<Key>();
		let active = scope HashSet<Key>();
		for (let (key,value) in mPairs)
		{
			active.Add(key);
			if (endpoints.ContainsKey(key)) persistent.Add(key);
		}
		mRecords.Clear();
		// The provider appends events from its solve jobs, so which pair comes first varies between runs. Dispatch by
		// body pair; one pair's starts and stops (solid or trigger) stay in the order they happened.
		let order = scope List<int>(events.Length);
		for (int i < events.Length) order.Add(i);
		order.Sort(scope (i,j) =>
		{
			let x = Pair(events[i]), y = Pair(events[j]);
			if (x.a != y.a) return (x.a < y.a) ? -1 : 1;
			if (x.b != y.b) return (x.b < y.b) ? -1 : 1;
			return i <=> j;
		});
		for (let index in order)
		{
			let event = events[index];
			let key = Pair(event);
			if (persistent.Contains(key)) continue;
			if (event.started != 0)
			{
				if (active.Add(key)) Emit(key,0,endpoints);
			}
			else if (active.Remove(key)) Emit(key,1,endpoints);
		}
		let keys = scope List<Key>();
		SortedKeys(endpoints,keys);
		for (let key in keys)
		{
			if (persistent.Contains(key)) Emit(key,2,endpoints);
			else if (active.Add(key)) Emit(key,0,endpoints);
		}
		// Fallback exits follow canonical order, independent of hash iteration.
		keys.Clear();
		for (let key in active)
			if (!endpoints.ContainsKey(key)) keys.Add(key);
		let stale = scope Dictionary<Key,int>();
		for (let key in keys) stale[key] = 0;
		keys.Clear(); SortedKeys(stale,keys);
		for (let key in keys) Emit(key,1,endpoints);
		mPairs.Clear();
		for (let (key,contact) in endpoints) mPairs[key] = contact;
		mTick = tick;
	}

	/// Reset after stop/unload or an exact restore; no fabricated Exit records.
	public void Clear()
	{
		mPairs.Clear(); mRecords.Clear(); mContacts.Clear(); mEvents.Clear(); mBodies.Clear(); mTick = 0;
	}
}

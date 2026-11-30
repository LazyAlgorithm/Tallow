using System;
using System.Collections;

namespace Tallow;

enum PhysicsContactPhase2D : int32 { Enter, Stay, Exit }
enum PhysicsContactError2D { None, ProviderUnavailable, ReadFailed, InvalidContact, InvalidEvent, ImpulseOverflow }

/// Entity and body-assignment generations captured with a contact. Null entity
/// and zero reference mean an unbound endpoint. Rebinding starts a new lifetime.
/// Historical IDs may be dead by dispatch time; resolve liveness before use.
struct PhysicsContactEntities2D
{
	public Entity a, b;
	public PhysicsBodyReference2D referenceA, referenceB;
}

/// Transient, dimension-specific ECS data. These types deliberately have no
/// [Component] authoring attribute: backend IDs and contact caches are never saved.
struct PhysicsContactPair2D
{
	public PhysicsContact2D contact;
	public PhysicsContactEntities2D entities;
	public bool hasEndpoint;
	public uint64 tick, enteredTick;
}

/// One ordered transition during a fixed tick. Enter and Exit may both occur
/// without an endpoint contact (CCD). Geometry, when present, is the endpoint
/// snapshot, not a reconstructed time-of-impact manifold.
struct PhysicsContactTransition2D
{
	public PhysicsContact2D contact;
	public PhysicsContactEntities2D entities;
	public bool hasEndpoint, removed;
	public PhysicsContactPhase2D phase;
	public uint64 tick;
	public int32 sequence;
}

/// Reconciles the planar provider's ordered solve/refresh transitions with its
/// final contact snapshot. Pair and transition entities live in the scene's
/// existing Flecs world. Run once after the last follower refresh, before callbacks.
class PhysicsContacts2D
{
	struct Key : IHashable, IEquatable<Key>
	{
		public uint32 a, b;
		public bool sensor;
		public int GetHashCode() => (int)(a * 31 + b) ^ (sensor ? 1 : 0);
		public bool Equals(Key other) => a == other.a && b == other.b && sensor == other.sensor;
	}

	World mWorld;
	PhysicsBodies2D mBodies;
	Dictionary<Key, Entity> mPairs = new .() ~ delete _;
	List<Entity> mTransitions = new .() ~ delete _;
	List<PhysicsContact2D> mContacts = new .() ~ delete _;
	List<PhysicsPairEvent2D> mEvents = new .() ~ delete _;
	uint64 mTick;

	public this(World world, PhysicsBodies2D bodies = null) { mWorld = world; mBodies = bodies; }
	public ~this() { Clear(); }
	public int PairCount => mPairs.Count;
	public int TransitionCount => mTransitions.Count;
	/// A borrowed entity, valid until the next successful Publish or Clear.
	public Entity TransitionAt(int index) => mTransitions[index];
	public uint64 Tick => mTick;
	public PhysicsContactError2D LastError { get; private set; }

	bool Fail(PhysicsContactError2D error) { LastError = error; return false; }

	static Key Pair(uint32 a, uint32 b, bool sensor) => .() { a = Math.Min(a,b), b = Math.Max(a,b), sensor = sensor };
	static PhysicsContact2D Canonical(PhysicsContact2D c)
	{
		var c;
		if (c.bodyA > c.bodyB)
		{
			Swap!(c.bodyA, c.bodyB);
			c.normal = c.normal * -1;
		}
		return c;
	}

	/// Buffer sizing and reads finish before modifying the published state. A
	/// provider error preserves the previous tick; callers must report the failure.
	public bool Capture(PhysicsWorld2D physics)
	{
		if (physics == null) return Fail(.ProviderUnavailable);
		let contacts = physics.Contacts(.());
		let events = physics.PairEvents(.());
		if (contacts < 0 || events < 0) return Fail(.ReadFailed);
		mContacts.Resize(contacts); mEvents.Resize(events);
		if (physics.Contacts(.(mContacts.Ptr,mContacts.Count)) != contacts ||
			physics.PairEvents(.(mEvents.Ptr,mEvents.Count)) != events) return Fail(.ReadFailed);
		return Publish(.(mContacts.Ptr,mContacts.Count), .(mEvents.Ptr,mEvents.Count));
	}

	PhysicsContactEntities2D Resolve(Key key)
	{
		PhysicsContactEntities2D entities = .();
		if (mBodies != null)
		{
			mBodies.TrySnapshot(key.a, out entities.a, out entities.referenceA);
			mBodies.TrySnapshot(key.b, out entities.b, out entities.referenceB);
		}
		return entities;
	}

	static bool SameReference(PhysicsBodyReference2D a, PhysicsBodyReference2D b) =>
		a.worldGeneration == b.worldGeneration && a.bindingGeneration == b.bindingGeneration && a.body == b.body;

	static bool SameAssignment(PhysicsContactEntities2D a, PhysicsContactEntities2D b) =>
		a.a == b.a && a.b == b.b && SameReference(a.referenceA,b.referenceA) && SameReference(a.referenceB,b.referenceB);

	void Emit(Key key, PhysicsContactPhase2D phase, bool removed, Dictionary<Key, PhysicsContact2D> endpoints,
		PhysicsContactEntities2D entities)
	{
		PhysicsContactTransition2D data = .();
		data.contact = .() { bodyA = key.a, bodyB = key.b, sensor = key.sensor ? 1 : 0 };
		data.hasEndpoint = endpoints.TryGetValue(key, let contact);
		if (data.hasEndpoint) data.contact = contact;
		data.phase = phase; data.removed = removed;
		data.entities = entities;
		data.tick = mTick; data.sequence = (int32)mTransitions.Count;
		let entity = mWorld.Create();
		mWorld.Set<PhysicsContactTransition2D>(entity, data);
		mTransitions.Add(entity);
	}

	void Enter(Key key, Dictionary<Key, PhysicsContact2D> endpoints)
	{
		if (mPairs.ContainsKey(key)) return;
		PhysicsContactPair2D data = .();
		data.contact = .() { bodyA = key.a, bodyB = key.b, sensor = key.sensor ? 1 : 0 };
		data.hasEndpoint = endpoints.TryGetValue(key, let contact);
		if (data.hasEndpoint) data.contact = contact;
		data.tick = mTick; data.enteredTick = mTick;
		data.entities = Resolve(key);
		let entity = mWorld.Create();
		mWorld.Set<PhysicsContactPair2D>(entity, data);
		mPairs[key] = entity;
		Emit(key, .Enter, false, endpoints, data.entities);
	}

	void Exit(Key key, bool removed, Dictionary<Key, PhysicsContact2D> endpoints)
	{
		if (mPairs.GetAndRemove(key) case .Ok(let pair))
		{
			let entities = mWorld.Get<PhysicsContactPair2D>(pair.value).entities;
			Emit(key, .Exit, removed, endpoints, entities);
			mWorld.Delete(pair.value);
		}
	}

	static void SortedKeys<T>(Dictionary<Key, T> dictionary, List<Key> keys)
	{
		for (let (key, value) in dictionary) keys.Add(key);
		keys.Sort(scope (a,b) => a.a != b.a ? (a.a < b.a ? -1 : 1) :
			(a.b != b.b ? (a.b < b.b ? -1 : 1) : (a.sensor == b.sensor ? 0 : (a.sensor ? 1 : -1))));
	}

	/// Internal snapshot seam for conformance tests. The provider supplies stable,
	/// world-scoped body IDs; this class never looks up a 3D body or emits callbacks.
	bool Publish(Span<PhysicsContact2D> contacts, Span<PhysicsPairEvent2D> events)
	{
		Runtime.Assert(!mWorld.IsDeferred, "Contact reconciliation requires immediate ECS writes.");
		// Validate the entire batch before touching published ECS entities. Events
		// retain removed body IDs: validation must never require live membership.
		for (let e in events)
			if (e.bodyA == 0 || e.bodyB == 0 || e.bodyA == e.bodyB ||
				(e.sensor != 0 && e.sensor != 1) || (e.started != 0 && e.started != 1) ||
				(e.removed != 0 && e.removed != 1) || (e.started != 0 && e.removed != 0))
				return Fail(.InvalidEvent);
		let endpoints = scope Dictionary<Key, PhysicsContact2D>();
		for (let c in contacts)
		{
			if (c.bodyA == 0 || c.bodyB == 0 || c.bodyA == c.bodyB || (c.sensor != 0 && c.sensor != 1) ||
				!c.point.x.IsFinite || !c.point.y.IsFinite || !c.normal.x.IsFinite || !c.normal.y.IsFinite ||
				!c.impulse.IsFinite || c.impulse < 0) return Fail(.InvalidContact);
			let key = Pair(c.bodyA,c.bodyB,c.sensor != 0);
			var contact = Canonical(c);
			// Multiple manifold points form one pair; retain the first geometry and
			// accumulate the reported impulse, never duplicate Enter/Stay records.
			if (endpoints.TryGetValue(key, let first))
			{
				contact = first; contact.impulse += c.impulse;
				if (!contact.impulse.IsFinite) return Fail(.ImpulseOverflow);
			}
			endpoints[key] = contact;
		}
		for (let entity in mTransitions) mWorld.Delete(entity);
		mTransitions.Clear(); mTick++;
		for (let e in events)
		{
			let key = Pair(e.bodyA,e.bodyB,e.sensor != 0);
			if (e.started != 0) Enter(key,endpoints);
			else Exit(key,e.removed != 0,endpoints);
		}
		let keys = scope List<Key>();
		SortedKeys(endpoints,keys);
		for (let key in keys)
		{
			// A native pair can survive component teardown/reassignment. Never
			// deliver Stay to a different assignment, even on the same entity.
			let current = Resolve(key);
			if (mPairs.TryGetValue(key,let previous) &&
				!SameAssignment(mWorld.Get<PhysicsContactPair2D>(previous).entities,current))
				Exit(key,false,endpoints);
			Enter(key,endpoints);
			let entity = mPairs[key];
			var data = *mWorld.Get<PhysicsContactPair2D>(entity);
			data.contact = endpoints[key]; data.hasEndpoint = true; data.tick = mTick;
			data.entities = current;
			mWorld.Set<PhysicsContactPair2D>(entity,data);
			if (data.enteredTick != mTick) Emit(key,.Stay,false,endpoints,data.entities);
		}
		keys.Clear(); SortedKeys(mPairs,keys);
		for (let key in keys)
			if (!endpoints.ContainsKey(key)) Exit(key,false,endpoints);
		LastError = .None;
		return true;
	}

	/// Calls this tick's ordered transitions on every enabled component of each bound endpoint.
	/// Both sides resolve fresh per transition, so a callback that destroys an object, removes a
	/// component or disables one stops the remaining callbacks of that pair. Unbound endpoints
	/// (native/test bodies) never report. Call after capture, and only for a tick that captured.
	public void Dispatch()
	{
		if (mBodies == null || mTransitions.Count == 0) return;
		// Copy first: a callback may clear or recapture this state.
		let transitions = scope List<PhysicsContactTransition2D>();
		for (let entity in mTransitions)
			transitions.Add(*mWorld.Get<PhysicsContactTransition2D>(entity));
		let components = scope List<Component>();
		for (let data in transitions)
		{
			for (int side < 2)
			{
				let selfRef = side == 0 ? data.entities.referenceA : data.entities.referenceB;
				let otherRef = side == 0 ? data.entities.referenceB : data.entities.referenceA;
				let self = mBodies.ResolveGameObject(selfRef);
				if (self == null || !self.ActiveInHierarchy) continue;
				let other = mBodies.ResolveGameObject(otherRef);
				Collision2D collision = .();
				collision.gameObject = other;
				collision.point = data.contact.point;
				// Out of the other object, towards this one. Canonical normals point A -> B.
				collision.normal = side == 0 ? data.contact.normal * -1 : data.contact.normal;
				collision.impulse = data.contact.impulse;
				components.Clear();
				components.AddRange(self.Components);
				for (let component in components)
				{
					// An earlier callback can remove a component or destroy the object.
					if (mBodies.ResolveGameObject(selfRef) != self || !self.Components.Contains(component) || !component.Enabled)
						continue;
					if (data.contact.sensor != 0)
					{
						if (data.phase == .Enter) component.OnTriggerEnter2D(other);
						else if (data.phase == .Stay) component.OnTriggerStay2D(other);
						else component.OnTriggerExit2D(other);
					}
					else if (data.phase == .Enter) component.OnCollisionEnter2D(collision);
					else if (data.phase == .Stay) component.OnCollisionStay2D(collision);
					else component.OnCollisionExit2D(collision);
				}
			}
		}
	}

	/// Stop/unload drops transient state without manufacturing gameplay exits.
	public void Clear()
	{
		for (let entity in mTransitions) mWorld.Delete(entity);
		for (let (key, entity) in mPairs) mWorld.Delete(entity);
		mTransitions.Clear(); mPairs.Clear();
		mContacts.Clear(); mEvents.Clear(); mTick = 0;
		LastError = .None;
	}
}

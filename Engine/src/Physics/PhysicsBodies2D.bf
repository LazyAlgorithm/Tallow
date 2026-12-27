using System;
using System.Collections;

namespace Tallow;

/// Runtime-only identity. Scope changes when a scene's planar world is retired;
/// provider IDs alone can repeat after play restarts and in other scenes.
/// Binding generation also retires references after unbind/rebind in one run.
struct PhysicsBodyReference2D
{
	public uint64 worldGeneration;
	public uint64 bindingGeneration;
	public uint32 body;
}

/// Lives beside 3D component data on the GameObject's existing entity. No
/// authoring attribute: neither provider IDs nor scopes belong in scene files.
struct PhysicsBodyBinding2D
{
	public PhysicsBodyReference2D reference;
}

enum PhysicsBodyBindingError2D { None, DeferredWorld, InvalidObject, InvalidBody, BodyAlreadyBound, ObjectAlreadyBound, BodyOwned }

/// Borrowed body identities, not body ownership. The authored synchronizer must
/// create/destroy bodies and bind/unbind them. This registry never changes either
/// physics world, Transform, enabled state or authored component settings.
class PhysicsBodies2D
{
	struct Binding
	{
		public Entity entity;
		public uint64 generation;
		/// Auxiliary: which of the object's extra bodies it is, the same on every machine.
		public uint64 key;
	}

	/// Counts bodies and joints that came, went or had a setting changed by a component (see PhysicsWorld.BodyGeneration).
	public uint32 Changes;
	/// How many times game code or the network, not the solver, has put a dynamic body somewhere (see PhysicsWorld.Teleports).
	public uint32 Teleports;
	static uint64 sScope;
	uint64 mNextBinding;
	Scene mScene;
	uint64 mScope;
	Dictionary<uint32, Binding> mBodies = new .() ~ delete _;
	// Owned bodies cannot be reassigned through the borrowed registry, even
	// after external unbind/prune. Only their owner may release this reservation.
	Dictionary<uint32, uint64> mOwned = new .() ~ delete _;
	// Further static bodies of an object (a tilemap's colliders): they resolve to it, but are not its body, so
	// they have no ECS binding data and the synchronizers never see them.
	Dictionary<uint32, Binding> mAuxiliary = new .() ~ delete _;

	public this(Scene scene) { mScene = scene; mScope = ++sScope; }
	public ~this() { Clear(); }
	public int Count => mBodies.Count;
	public uint64 WorldGeneration => mScope;

	void Reserve(uint32 body, uint64 generation)
	{
		Runtime.Assert(!mOwned.ContainsKey(body));
		mOwned[body] = generation;
	}
	bool Owns(PhysicsBodyReference2D reference)
	{
		if (reference.worldGeneration != mScope) return false;
		if (!mOwned.TryGetValue(reference.body,let generation)) return false;
		return generation == reference.bindingGeneration;
	}
	void ReleaseReservation(PhysicsBodyReference2D reference)
	{
		if (Owns(reference)) mOwned.Remove(reference.body);
	}

	bool Matches(Entity entity, uint32 body)
	{
		if (!mBodies.TryGetValue(body, let binding) || binding.entity.id != entity.id) return false;
		if (!mScene.World.IsAlive(entity)) return false;
		let data = mScene.World.Get<PhysicsBodyBinding2D>(entity);
		return data != null && data.reference.worldGeneration == mScope && data.reference.body == body &&
			data.reference.bindingGeneration == binding.generation;
	}

	bool LiveObject(Entity entity)
	{
		if (!mScene.World.IsAlive(entity)) return false;
		let link = mScene.World.Get<ObjectLink>(entity);
		return link != null && link.gameObject != null && !link.gameObject.IsDestroyed;
	}

	public PhysicsBodyBindingError2D Bind(GameObject gameObject, uint32 body, out PhysicsBodyReference2D reference)
	{
		reference = .();
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (gameObject == null || gameObject.Scene != mScene || gameObject.IsDestroyed || !LiveObject(gameObject.Entity))
			return .InvalidObject;
		if (body == 0 || mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0) return .InvalidBody;
		let entity = gameObject.Entity;
		if (mAuxiliary.ContainsKey(body)) return .BodyAlreadyBound;
		if (mBodies.TryGetValue(body, let bound))
		{
			if (bound.entity.id != entity.id || !Matches(entity,body)) return .BodyAlreadyBound;
			reference = .() { worldGeneration = mScope, bindingGeneration = bound.generation, body = body };
			return .None;
		}
		if (mOwned.ContainsKey(body)) return .BodyOwned;
		if (mScene.World.Has<PhysicsBodyBinding2D>(entity)) return .ObjectAlreadyBound;
		reference = .() { worldGeneration = mScope, bindingGeneration = ++mNextBinding, body = body };
		mScene.World.Set<PhysicsBodyBinding2D>(entity,.() { reference = reference });
		mBodies[body] = .() { entity = entity, generation = reference.bindingGeneration };
		Changes++;
		return .None;
	}

	/// Lets contacts and queries on an extra body report `gameObject`; `key` tells its extra bodies apart. The caller owns the body and unbinds it before
	/// destroying it.
	public bool BindAuxiliary(GameObject gameObject, uint32 body, uint64 key)
	{
		if (gameObject == null || gameObject.Scene != mScene || gameObject.IsDestroyed || !LiveObject(gameObject.Entity))
			return false;
		if (body == 0 || mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0 || mBodies.ContainsKey(body) ||
			mAuxiliary.ContainsKey(body) || mOwned.ContainsKey(body))
			return false;
		mAuxiliary[body] = .() { entity = gameObject.Entity, generation = ++mNextBinding, key = key };
		Changes++;
		return true;
	}

	public void UnbindAuxiliary(uint32 body)
	{
		if (mAuxiliary.Remove(body))
			Changes++;
	}

	/// Query hits contain current world-local IDs. Store the scoped reference if
	/// retaining a hit beyond this run. Unbound native/test bodies resolve to null.
	public bool TryResolve(uint32 body, out Entity entity)
	{
		entity = .Null;
		if (mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0) return false;
		if (mAuxiliary.TryGetValue(body, let extra))
		{
			if (!LiveObject(extra.entity)) return false;
			entity = extra.entity;
			return true;
		}
		if (!mBodies.TryGetValue(body, let found) || !Matches(found.entity,body) || !LiveObject(found.entity)) return false;
		entity = found.entity;
		return true;
	}

	uint64 GenerationOf(uint32 body)
	{
		if (mAuxiliary.TryGetValue(body, let extra)) return extra.generation;
		return mBodies.TryGetValue(body, let binding) ? binding.generation : 0;
	}

	/// Current contact endpoint snapshot. Both outputs are cleared on failure;
	/// retained identity must carry the assignment, not only the entity or body.
	public bool TrySnapshot(uint32 body, out Entity entity, out PhysicsBodyReference2D reference)
	{
		reference = .();
		if (!TryResolve(body,out entity)) return false;
		reference = .() { worldGeneration = mScope, bindingGeneration = GenerationOf(body), body = body };
		return true;
	}

	public bool TryResolve(PhysicsBodyReference2D reference, out Entity entity)
	{
		entity = .Null;
		if (reference.worldGeneration != mScope) return false;
		if (reference.bindingGeneration == 0 || reference.bindingGeneration != GenerationOf(reference.body)) return false;
		return TryResolve(reference.body,out entity);
	}

	public GameObject ResolveGameObject(PhysicsBodyReference2D reference)
	{
		if (!TryResolve(reference, let entity)) return null;
		return mScene.World.Get<ObjectLink>(entity).gameObject;
	}

	/// Exact reference and entity required: delayed teardown cannot remove a new
	/// run's binding, a later assignment of the same body, or another object's
	/// binding. Does not destroy the provider body.
	public bool Unbind(Entity entity, PhysicsBodyReference2D reference)
	{
		if (mScene.World.IsDeferred || reference.worldGeneration != mScope) return false;
		if (!mBodies.TryGetValue(reference.body, let found) || found.entity.id != entity.id ||
			found.generation != reference.bindingGeneration) return false;
		if (Matches(entity,reference.body)) mScene.World.Remove<PhysicsBodyBinding2D>(entity);
		mBodies.Remove(reference.body);
		Changes++;
		return true;
	}

	/// After contact capture: drop dead bodies/objects and externally removed ECS
	/// bindings. Resolution refuses them immediately, even before this cleanup.
	public void Prune()
	{
		Runtime.Assert(!mScene.World.IsDeferred, "Body binding cleanup requires immediate ECS writes.");
		let dead = scope List<uint32>();
		for (let (body, binding) in mBodies)
			if (!Matches(binding.entity,body) || !LiveObject(binding.entity) || mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0)
				dead.Add(body);
		for (let body in dead)
			Unbind(mBodies[body].entity,.() { worldGeneration = mScope, bindingGeneration = mBodies[body].generation, body = body });
		dead.Clear();
		for (let (body, binding) in mAuxiliary)
			if (!LiveObject(binding.entity) || mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0)
				dead.Add(body);
		for (let body in dead)
			UnbindAuxiliary(body);
	}

	public void Clear()
	{
		Runtime.Assert(!mScene.World.IsDeferred, "Body binding cleanup requires immediate ECS writes.");
		for (let (body, binding) in mBodies)
			if (Matches(binding.entity,body)) mScene.World.Remove<PhysicsBodyBinding2D>(binding.entity);
		mBodies.Clear();
		mAuxiliary.Clear();
		mOwned.Clear();
		mScope = ++sScope;
	}
}

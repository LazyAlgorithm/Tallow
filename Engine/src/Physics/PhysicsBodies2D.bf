using System;
using System.Collections;

namespace Tallow;

/// Runtime-only identity. Scope changes when a scene's planar world is retired;
/// provider IDs alone can repeat after play restarts and in other scenes.
struct PhysicsBodyReference2D
{
	public uint64 worldGeneration;
	public uint32 body;
}

/// Lives beside 3D component data on the GameObject's existing entity. No
/// authoring attribute: neither provider IDs nor scopes belong in scene files.
struct PhysicsBodyBinding2D
{
	public PhysicsBodyReference2D reference;
}

enum PhysicsBodyBindingError2D { None, DeferredWorld, InvalidObject, InvalidBody, BodyAlreadyBound, ObjectAlreadyBound }

/// Borrowed body identities, not body ownership. The authored synchronizer must
/// create/destroy bodies and bind/unbind them. This registry never changes either
/// physics world, Transform, enabled state or authored component settings.
class PhysicsBodies2D
{
	static uint64 sScope;
	Scene mScene;
	uint64 mScope;
	Dictionary<uint32, Entity> mBodies = new .() ~ delete _;

	public this(Scene scene) { mScene = scene; mScope = ++sScope; }
	public ~this() { Clear(); }
	public int Count => mBodies.Count;

	bool Matches(Entity entity, uint32 body)
	{
		if (!mScene.World.IsAlive(entity)) return false;
		let data = mScene.World.Get<PhysicsBodyBinding2D>(entity);
		return data != null && data.reference.worldGeneration == mScope && data.reference.body == body;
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
		if (mBodies.TryGetValue(body, let bound))
		{
			if (bound.id != entity.id || !Matches(entity,body)) return .BodyAlreadyBound;
			reference = .() { worldGeneration = mScope, body = body };
			return .None;
		}
		if (mScene.World.Has<PhysicsBodyBinding2D>(entity)) return .ObjectAlreadyBound;
		reference = .() { worldGeneration = mScope, body = body };
		mScene.World.Set<PhysicsBodyBinding2D>(entity,.() { reference = reference });
		mBodies[body] = entity;
		return .None;
	}

	/// Query hits contain current world-local IDs. Store the scoped reference if
	/// retaining a hit beyond this run. Unbound native/test bodies resolve to null.
	public bool TryResolve(uint32 body, out Entity entity)
	{
		entity = .Null;
		if (mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0) return false;
		if (!mBodies.TryGetValue(body, let found) || !Matches(found,body) || !LiveObject(found)) return false;
		entity = found;
		return true;
	}

	public bool TryResolve(PhysicsBodyReference2D reference, out Entity entity)
	{
		entity = .Null;
		return reference.worldGeneration == mScope && TryResolve(reference.body,out entity);
	}

	public GameObject ResolveGameObject(PhysicsBodyReference2D reference)
	{
		if (!TryResolve(reference, let entity)) return null;
		return mScene.World.Get<ObjectLink>(entity).gameObject;
	}

	/// Exact reference and entity required: delayed teardown cannot remove a new
	/// run's binding, or another object's binding. Does not destroy the provider body.
	public bool Unbind(Entity entity, PhysicsBodyReference2D reference)
	{
		if (mScene.World.IsDeferred || reference.worldGeneration != mScope) return false;
		if (!mBodies.TryGetValue(reference.body, let found) || found.id != entity.id) return false;
		mBodies.Remove(reference.body);
		if (Matches(entity,reference.body)) mScene.World.Remove<PhysicsBodyBinding2D>(entity);
		return true;
	}

	/// After contact capture: drop dead bodies/objects and externally removed ECS
	/// bindings. Resolution refuses them immediately, even before this cleanup.
	public void Prune()
	{
		Runtime.Assert(!mScene.World.IsDeferred, "Body binding cleanup requires immediate ECS writes.");
		let dead = scope List<uint32>();
		for (let (body, entity) in mBodies)
			if (!Matches(entity,body) || !LiveObject(entity) || mScene.Physics2D == null || mScene.Physics2D.BodyStatus(body) < 0)
				dead.Add(body);
		for (let body in dead)
			Unbind(mBodies[body],.() { worldGeneration = mScope, body = body });
	}

	public void Clear()
	{
		Runtime.Assert(!mScene.World.IsDeferred, "Body binding cleanup requires immediate ECS writes.");
		for (let (body, entity) in mBodies)
			if (Matches(entity,body)) mScene.World.Remove<PhysicsBodyBinding2D>(entity);
		mBodies.Clear();
		mScope = ++sScope;
	}
}

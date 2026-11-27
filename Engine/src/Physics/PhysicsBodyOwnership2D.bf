using System;
using System.Collections;

namespace Tallow;

enum PhysicsBodyOwnershipError2D
{
	None, NotPlaying, DeferredWorld, InvalidComponents, AlreadyOwned,
	CreationFailed, RollbackPending, InvalidReference, WorldChanged, ProviderFailure
}

/// Transient state beside authored data on the existing GameObject entity.
/// The scene's ownership ledger survives external removal of this component.
struct PhysicsOwnedBody2D
{
	public PhysicsBodyReference2D reference;
}

/// Owns only bodies created through this service. The pending pose coordinator
/// must still choose effective motion and explicitly request creation.
class PhysicsBodyOwnership2D
{
	struct Owned
	{
		public Entity entity;
		public PhysicsBodyReference2D reference;
		public bool recovery, releasePending;
	}
	Scene mScene;
	PhysicsWorld2D mProvider;
	uint64 mGeneration;
	Dictionary<uint32, Owned> mOwned = new .() ~ delete _;
	public this(Scene scene) { mScene = scene; }
	public int Count => mOwned.Count;
	public PhysicsBodyCreationError2D LastCreationError { get; private set; }

	bool Current => mScene.Physics2D != null && mScene.Physics2D == mProvider &&
		mScene.Bodies2D.WorldGeneration == mGeneration;

	bool Enabled(Entity entity)
	{
		if (!mScene.World.IsAlive(entity)) return false;
		let link = mScene.World.Get<ObjectLink>(entity);
		let obj = link != null ? link.gameObject : null;
		if (obj == null || obj.IsDestroyed || !obj.ActiveInHierarchy) return false;
		let body = obj.GetComponent<Rigidbody2D>(); let collider = obj.GetComponent<Collider2D>();
		return body && collider && body.enabled && collider.enabled;
	}

	public PhysicsBodyOwnershipError2D Create(GameObject obj, PhysicsPreparedBody2D prepared,
		PhysicsMotion effectiveMotion, out PhysicsBodyReference2D reference)
	{
		reference = default; LastCreationError = .None;
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mScene.IsPlaying || mScene.Physics2D == null) return .NotPlaying;
		if (obj == null || obj.Scene != mScene || !Enabled(obj.Entity)) return .InvalidComponents;
		for (let (id, owned) in mOwned) if (owned.entity == obj.Entity) return .AlreadyOwned;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		mProvider = mScene.Physics2D; mGeneration = mScene.Bodies2D.WorldGeneration;
		uint32 recovery = 0;
		LastCreationError = PhysicsBodyCreation2D.Create(mScene,obj,prepared,effectiveMotion,out reference,out recovery);
		if (LastCreationError != .None && recovery == 0) return .CreationFailed;
		Owned owned = .() { entity = obj.Entity, reference = reference, recovery = recovery != 0 };
		if (owned.recovery)
			owned.reference = .() { worldGeneration = mGeneration, body = recovery };
		mOwned[owned.reference.body] = owned;
		mScene.Bodies2D.[Friend]Reserve(owned.reference.body,owned.reference.bindingGeneration);
		if (owned.recovery) return .RollbackPending;
		mScene.World.Set<PhysicsOwnedBody2D>(obj.Entity,.() { reference = reference });
		return .None;
	}

	static bool Same(PhysicsBodyReference2D a, PhysicsBodyReference2D b) => a == b;

	void RemoveState(Owned owned)
	{
		if (!mScene.World.IsAlive(owned.entity)) return;
		let data = mScene.World.Get<PhysicsOwnedBody2D>(owned.entity);
		if (data != null && Same(data.reference,owned.reference)) mScene.World.Remove<PhysicsOwnedBody2D>(owned.entity);
	}

	PhysicsBodyOwnershipError2D ReleaseOwned(Owned owned)
	{
		if (!Current || !mScene.Bodies2D.[Friend]Owns(owned.reference)) return .WorldChanged;
		// A missing provider body is already released. A provider refusal retains
		// ownership, reservation and ECS state for retry; never report success.
		if (mProvider.BodyStatus(owned.reference.body) >= 0 && !mProvider.DestroyBody(owned.reference.body))
		{
			var retry = owned; retry.releasePending = true;
			mOwned[owned.reference.body] = retry;
			return .ProviderFailure;
		}
		mScene.Bodies2D.Unbind(owned.entity,owned.reference);
		mScene.Bodies2D.[Friend]ReleaseReservation(owned.reference);
		RemoveState(owned); mOwned.Remove(owned.reference.body);
		return .None;
	}

	public PhysicsBodyOwnershipError2D Release(PhysicsBodyReference2D reference)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mOwned.TryGetValue(reference.body,let owned) || owned.recovery || !Same(reference,owned.reference))
			return .InvalidReference;
		return ReleaseOwned(owned);
	}

	/// Called before solve, after script edits: removed/disabled components and
	/// destroyed/inactive objects cannot leave an owned collider in the solver.
	/// Does not create bodies on reenable or synchronize settings/pose edits.
	public PhysicsBodyOwnershipError2D Sweep(bool all = false)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		var error = PhysicsBodyOwnershipError2D.None;
		let pending = scope List<Owned>();
		for (let (id, owned) in mOwned)
		{
			let data = mScene.World.IsAlive(owned.entity) ? mScene.World.Get<PhysicsOwnedBody2D>(owned.entity) : null;
			if (all || owned.recovery || owned.releasePending || !Enabled(owned.entity) || data == null || !Same(data.reference,owned.reference) ||
				!mScene.Bodies2D.TryResolve(owned.reference,?)) pending.Add(owned);
		}
		for (let owned in pending)
		{
			let result = ReleaseOwned(owned);
			if (error == .None) error = result;
		}
		return error;
	}

	/// Only Scene shutdown may abandon failed cleanup: its next action must be
	/// retirement/disposal of the entire provider world. Never touches that world.
	public void Retire()
	{
		Runtime.Assert(!mScene.World.IsDeferred);
		for (let (id, owned) in mOwned) RemoveState(owned);
		mOwned.Clear(); mProvider = null; mGeneration = 0; LastCreationError = .None;
	}
}

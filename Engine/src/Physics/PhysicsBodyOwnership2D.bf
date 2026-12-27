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

/// Owns only bodies created through this service. The scene's synchronizer creates
/// eligible authored bodies automatically after Starts and replaces them when
/// authored geometry changes; the pose coordinator still owns effective motion.
class PhysicsBodyOwnership2D
{
	struct Owned
	{
		public Entity entity;
		public PhysicsBodyReference2D reference;
		public PhysicsPreparedBody2D prepared, applied;
		/// Additional colliders consumed at creation, in provider index order.
		/// Freed with the record; null for an explicit single-collider creation.
		public PhysicsPreparedColliders2D colliders;
		public bool recovery, releasePending, settingsPending;
	}
	Scene mScene;
	PhysicsWorld2D mProvider;
	uint64 mGeneration;
	Dictionary<uint32, Owned> mOwned = new .() ~ delete _;
	public this(Scene scene) { mScene = scene; }
	public int Count => mOwned.Count;
	public PhysicsBodyCreationError2D LastCreationError { get; private set; }

	/// Whether the live owned body on bodyEntity consumed the collider on
	/// colliderEntity. The body's own object is its creation collider; additional
	/// colliders are the descendant objects in the creation snapshot.
	public bool Includes(Entity bodyEntity, Entity colliderEntity)
	{
		for (let (id, owned) in mOwned)
		{
			if (!(owned.entity == bodyEntity) || owned.recovery) continue;
			if (colliderEntity == bodyEntity) return !owned.prepared.hollow;
			if (owned.colliders != null)
				for (let c in owned.colliders.items) if (c.entity == colliderEntity) return true;
			return false;
		}
		return false;
	}

	bool Current => mScene.Physics2D != null && mScene.Physics2D == mProvider &&
		mScene.Bodies2D.WorldGeneration == mGeneration;

	bool Enabled(Entity entity)
	{
		if (!mScene.World.IsAlive(entity)) return false;
		let link = mScene.World.Get<ObjectLink>(entity);
		let obj = link != null ? link.gameObject : null;
		if (obj == null || obj.IsDestroyed || !obj.ActiveInHierarchy) return false;
		let body = obj.GetComponent<Rigidbody2D>();
		return body && body.enabled;
	}

	public PhysicsBodyOwnershipError2D Create(GameObject obj, PhysicsPreparedBody2D prepared,
		PhysicsMotion effectiveMotion, out PhysicsBodyReference2D reference) =>
		Create(obj,prepared,null,effectiveMotion,out reference);

	/// Explicit creation with optionally prepared additional colliders. The caller
	/// keeps ownership of `colliders` if this returns without retaining a record.
	public PhysicsBodyOwnershipError2D Create(GameObject obj, PhysicsPreparedBody2D prepared,
		PhysicsPreparedColliders2D colliders, PhysicsMotion effectiveMotion, out PhysicsBodyReference2D reference)
	{
		reference = default; LastCreationError = .None;
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mScene.IsPlaying || mScene.Physics2D == null) return .NotPlaying;
		if (obj == null || obj.Scene != mScene || !Enabled(obj.Entity)) return .InvalidComponents;
		for (let (id, owned) in mOwned) if (owned.entity == obj.Entity) return .AlreadyOwned;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		mProvider = mScene.Physics2D; mGeneration = mScene.Bodies2D.WorldGeneration;
		uint32 recovery = 0;
		LastCreationError = PhysicsBodyCreation2D.Create(mScene,obj,prepared,colliders,effectiveMotion,out reference,out recovery);
		if (LastCreationError != .None && recovery == 0) return .CreationFailed;
		Owned owned = .() { entity = obj.Entity, reference = reference, prepared = prepared, applied = prepared,
			colliders = colliders, recovery = recovery != 0 };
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
		// Retire owned constraints first, including direct endpoint release. Native
		// auto-removal alone would leave their published assignments stale.
		var retry = owned; retry.releasePending = true;
		mOwned[owned.reference.body] = retry;
		if (mScene.OwnedJoints2D.[Friend]ReleaseEndpoint(owned.reference) != .None) return .ProviderFailure;
		// A missing provider body is already released. A provider refusal retains
		// ownership, reservation and ECS state for retry; never report success.
		if (mProvider.BodyStatus(owned.reference.body) >= 0 && !mProvider.DestroyBody(owned.reference.body))
		{
			return .ProviderFailure;
		}
		mScene.Bodies2D.Unbind(owned.entity,owned.reference);
		mScene.Bodies2D.[Friend]ReleaseReservation(owned.reference);
		RemoveState(owned); mOwned.Remove(owned.reference.body);
		delete owned.colliders;
		return .None;
	}

	public PhysicsBodyOwnershipError2D Release(PhysicsBodyReference2D reference)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mOwned.TryGetValue(reference.body,let owned) || owned.recovery || !Same(reference,owned.reference))
			return .InvalidReference;
		return ReleaseOwned(owned);
	}

	static bool Near(float a, float b) => a.IsFinite && b.IsFinite &&
		Math.Abs((double)a-b) <= 1.0e-5 * Math.Max(1.0,Math.Max(Math.Abs((double)a),Math.Abs((double)b)));
	static bool Near(Vector2 a, Vector2 b) => Near(a.x,b.x) && Near(a.y,b.y);
	static bool SameGeometry(PhysicsPreparedBody2D a, PhysicsPreparedBody2D b)
	{
		// Gaining or losing the body's own collider replaces the body.
		if (a.hollow || b.hollow) return a.hollow == b.hollow;
		if (a.body.shape != b.body.shape || !Near(a.center,b.center)) return false;
		if (PhysicsAuthoring2D.IsPointShape(a.body.shape))
			return a.body.points.Near(b.body.points,1.0e-5f) && Near(a.localAngle,b.localAngle);
		if (a.body.shape == .Box && !Near(a.body.halfExtents,b.body.halfExtents)) return false;
		if (a.body.shape != .Box && !Near(a.body.radius,b.body.radius)) return false;
		if (a.body.shape == .Capsule && !Near(a.body.halfExtents.y,b.body.halfExtents.y)) return false;
		if (a.body.shape == .Circle) return true;
		let axisA = Vector2(Math.Cos(a.localAngle),Math.Sin(a.localAngle));
		let axisB = Vector2(Math.Cos(b.localAngle),Math.Sin(b.localAngle));
		// Centered boxes/capsules are invariant under a half turn. The signed
		// offset was compared separately; circles consume no local angle.
		return Near(axisA,axisB) || Near(axisA,axisB * -1.0f);
	}

	/// Additional colliders compare identity, consumed geometry, materials, mass,
	/// filtering and sensor state. Unlike the body's own live settings, any such
	/// edit replaces the compound body from current authoring.
	static bool SameCollider(PhysicsPreparedCollider2D a, PhysicsPreparedCollider2D b)
	{
		if (!(a.entity == b.entity) || a.shape.shape != b.shape.shape || a.shape.sensor != b.shape.sensor) return false;
		if (!a.shape.points.Near(b.shape.points,1.0e-5f)) return false;
		if (!Near(a.shape.halfExtents,b.shape.halfExtents) || !Near(a.shape.radius,b.shape.radius) ||
			!Near(a.center,b.center) || !Near(a.localAngle,b.localAngle)) return false;
		if (a.settings.mass != b.settings.mass || a.settings.friction != b.settings.friction ||
			a.settings.restitution != b.settings.restitution ||
			a.settings.membership != b.settings.membership || a.settings.mask != b.settings.mask) return false;
		return a.frictionCombine == b.frictionCombine && a.restitutionCombine == b.restitutionCombine;
	}

	static bool SameColliders(PhysicsPreparedColliders2D owned, List<PhysicsPreparedCollider2D> current)
	{
		if (owned == null) return current.IsEmpty;
		if (owned.items.Count != current.Count) return false;
		for (int i < current.Count) if (!SameCollider(owned.items[i],current[i])) return false;
		return true;
	}

	bool PrepareCurrent(Owned owned, out PhysicsPreparedBody2D current)
	{
		let obj = mScene.World.Get<ObjectLink>(owned.entity).gameObject;
		if (PhysicsBodyPreparation2D.PrepareObject(obj,out current) != .None || !SameGeometry(owned.prepared,current))
			return false;
		let colliders = scope List<PhysicsPreparedCollider2D>();
		if (PhysicsBodyPreparation2D.Gather(obj,current,colliders) != .None) return false;
		return SameColliders(owned.colliders,colliders);
	}

	// Apply independent live settings only. Keep the creation geometry snapshot:
	// acknowledging a setting must not reset its cumulative-drift tolerance.
	bool ApplySettings(Owned owned, PhysicsPreparedBody2D current)
	{
		let old = owned.applied; let id = owned.reference.body; let retry = owned.settingsPending;
		if ((retry || old.settings.mass != current.settings.mass) && !mProvider.SetMass(id,current.settings.mass)) return false;
		if ((retry || old.settings.gravityScale != current.settings.gravityScale) && !mProvider.SetGravityScale(id,current.settings.gravityScale)) return false;
		if ((retry || old.settings.linearDamping != current.settings.linearDamping) && !mProvider.SetLinearDamping(id,current.settings.linearDamping)) return false;
		if ((retry || old.settings.angularDamping != current.settings.angularDamping) && !mProvider.SetAngularDamping(id,current.settings.angularDamping)) return false;
		if ((retry || old.settings.allowSleep != current.settings.allowSleep) && !mProvider.SetAllowSleep(id,current.settings.allowSleep != 0)) return false;
		if ((retry || old.settings.continuous != current.settings.continuous) && !mProvider.SetContinuous(id,current.settings.continuous != 0)) return false;
		if ((retry || old.settings.freezeRotation != current.settings.freezeRotation) && !mProvider.SetFreezeRotation(id,current.settings.freezeRotation != 0)) return false;
		if ((retry || old.settings.membership != current.settings.membership || old.settings.mask != current.settings.mask) && !mProvider.SetCollisionFilter(id,current.settings.membership,current.settings.mask)) return false;
		if ((retry || old.settings.friction != current.settings.friction) && !mProvider.SetFriction(id,current.settings.friction)) return false;
		if ((retry || old.settings.restitution != current.settings.restitution) && !mProvider.SetRestitution(id,current.settings.restitution)) return false;
		if ((retry || old.frictionCombine != current.frictionCombine) && !mProvider.SetFrictionCombine(id,current.frictionCombine)) return false;
		if ((retry || old.restitutionCombine != current.restitutionCombine) && !mProvider.SetRestitutionCombine(id,current.restitutionCombine)) return false;
		if ((retry || old.body.sensor != current.body.sensor) && !mProvider.SetSensor(id,current.body.sensor != 0)) return false;
		return true;
	}

	/// Retire removed/disabled bodies and stale prepared geometry before solve;
	/// synchronize validated live settings on retained assignments. Motion/pose
	/// authority and automatic creation/replacement remain coordinator work.
	public PhysicsBodyOwnershipError2D Sweep(bool all = false)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		var error = PhysicsBodyOwnershipError2D.None;
		let pending = scope List<Owned>();
		for (let (id, owned) in mOwned) pending.Add(owned);
		for (var owned in pending)
		{
			let data = mScene.World.IsAlive(owned.entity) ? mScene.World.Get<PhysicsOwnedBody2D>(owned.entity) : null;
			PhysicsPreparedBody2D current = default;
			if (all || owned.recovery || owned.releasePending || !Enabled(owned.entity) || data == null || !Same(data.reference,owned.reference) ||
				!mScene.Bodies2D.TryResolve(owned.reference,?) || !PrepareCurrent(owned,out current))
			{
				let result = ReleaseOwned(owned);
				if (error == .None) error = result;
				continue;
			}
			// Publish uncertainty before calls, which may fail after native mutation.
			// Retry all current live values until a whole pass succeeds, even after
			// an edit reversal. Individual setters are idempotent on equal values.
			var uncertain = owned; uncertain.settingsPending = true;
			mOwned[owned.reference.body] = uncertain;
			if (!ApplySettings(owned,current))
			{
				if (error == .None) error = .ProviderFailure;
				continue;
			}
			if (owned.settingsPending || owned.applied.settings != current.settings || owned.applied.body.sensor != current.body.sensor ||
				owned.applied.frictionCombine != current.frictionCombine || owned.applied.restitutionCombine != current.restitutionCombine)
				mScene.Bodies2D.Changes++;
			owned.applied = current; owned.settingsPending = false;
			mOwned[owned.reference.body] = owned;
		}
		return error;
	}

	/// Only Scene shutdown may abandon failed cleanup: its next action must be
	/// retirement/disposal of the entire provider world. Never touches that world.
	public void Retire()
	{
		Runtime.Assert(!mScene.World.IsDeferred);
		for (let (id, owned) in mOwned) { RemoveState(owned); delete owned.colliders; }
		mOwned.Clear(); mProvider = null; mGeneration = 0; LastCreationError = .None;
	}

	/// Effective motion is what the solver actually runs. Until the pose
	/// coordinator resolves shared Transform ownership (D3b4), authored motion is
	/// authoritative for every body the scene synchronizes.
	static PhysicsMotion EffectiveMotion2D(Rigidbody2DData data) => data.bodyType;

	/// Authored bodies the scene solves: active objects with an enabled Rigidbody2D
	/// (with or without colliders), not already assigned through the borrowed registry
	/// or the owned ledger. Deterministic entity id order keeps provider body ids stable.
	void CreateMissing(out PhysicsBodyOwnershipError2D error)
	{
		error = .None;
		let candidates = scope List<Rigidbody2D>();
		mScene.Components<Rigidbody2D>(candidates);
		candidates.Sort(scope (a,b) => a.GameObject.Id <=> b.GameObject.Id);
		for (let body in candidates)
		{
			if (!body || !body.enabled) continue;
			let obj = body.GameObject;
			if (obj == null || obj.IsDestroyed || !obj.ActiveInHierarchy || obj.Scene != mScene) continue;
			let entity = obj.Entity;
			if (!mScene.World.IsAlive(entity)) continue;
			// A borrowed assignment already owns this entity's provider body, and a
			// published owned marker is handled by the sweep.
			if (mScene.World.Has<PhysicsBodyBinding2D>(entity) || mScene.World.Has<PhysicsOwnedBody2D>(entity)) continue;
			PhysicsPreparedBody2D prepared = default;
			if (PhysicsBodyPreparation2D.PrepareObject(obj,out prepared) != .None)
				continue; // Invalid authoring stays editable and is diagnosed through the component handles.
			// Additional descendant colliders form a compound body. Invalid authoring
			// anywhere in the compound keeps the whole body editable and uncreated.
			let colliders = new PhysicsPreparedColliders2D();
			if (PhysicsBodyPreparation2D.Gather(obj,prepared,colliders.items) != .None) { delete colliders; continue; }
			PhysicsBodyReference2D reference = default;
			let result = Create(obj,prepared,colliders,EffectiveMotion2D(body.Data),out reference);
			// Retained records (success or private rollback recovery) own the prepared
			// colliders; every other result returns ownership to this loop.
			if (result == .None || result == .RollbackPending)
			{
				if (error == .None && result != .None) error = result;
				continue;
			}
			delete colliders;
			if (result == .AlreadyOwned || result == .InvalidComponents) continue;
			// A borrowed body is not this service's to claim; ordinary rollback of a
			// failed creation is retried on the next pass. Provider/rollback failures
			// withhold the solve and keep the ledger for recovery.
			if (result == .CreationFailed && LastCreationError == .ObjectAlreadyBound) continue;
			if (error == .None) error = result;
		}
	}

	/// Automatic authored-body synchronization: retire removed/disabled/changed
	/// bodies, apply live settings to retained ones, then create or replace every
	/// eligible authored body from its current prepared authoring. Called after
	/// Starts and before solve; any error withholds planar solving and contact
	/// capture for that tick while ownership is retained for retry.
	public PhysicsBodyOwnershipError2D Synchronize(bool all = false)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mScene.IsPlaying || mScene.Physics2D == null) return .NotPlaying;
		let sweep = Sweep(all);
		if (sweep != .None) return sweep;
		PhysicsBodyOwnershipError2D error = .None;
		CreateMissing(out error);
		return error;
	}
}

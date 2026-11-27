using System;
using System.Collections;

namespace Tallow;

enum PhysicsJointOwnershipError2D
{
	None, NotPlaying, DeferredWorld, AlreadyOwned, ResolutionFailed,
	CreationFailed, RollbackPending, InvalidReference, WorldChanged, ProviderFailure
}

struct PhysicsJointReference2D
{
	public uint64 worldGeneration, assignment;
	public uint32 joint;
}

/// Transient same-entity publication, never an authored/serialized component.
struct PhysicsOwnedJoint2D
{
	public PhysicsJointReference2D reference;
	public PhysicsBodyReference2D a, b;
}

/// Explicit creation service for the pending synchronizer. Retains teardown
/// authority independently of removable ECS state and authored ObjectRefs.
class PhysicsJointOwnership2D
{
	struct Owned
	{
		public Entity entity;
		public PhysicsJointReference2D reference;
		public PhysicsBodyReference2D a, b;
		public Joint2DData authored;
		public bool recovery, releasePending;
	}
	Scene mScene;
	PhysicsWorld2D mProvider;
	uint64 mGeneration, mNextAssignment;
	Dictionary<uint32, Owned> mOwned = new .() ~ delete _;
	public this(Scene scene) { mScene = scene; }
	public int Count => mOwned.Count;
	public PhysicsJointResolutionError2D LastResolutionError { get; private set; }
	public PhysicsAuthoringError2D LastSettingsError { get; private set; }
	public PhysicsJointCreationError2D LastCreationError { get; private set; }
	bool Current => mScene.Physics2D != null && mScene.Physics2D == mProvider &&
		mScene.Bodies2D.WorldGeneration == mGeneration;

	public PhysicsJointOwnershipError2D Create(GameObject obj, out PhysicsJointReference2D reference)
	{
		reference = default; LastResolutionError = .None; LastSettingsError = .None; LastCreationError = .None;
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mScene.IsPlaying || mScene.Physics2D == null) return .NotPlaying;
		if (obj != null && obj.Scene == mScene)
			for (let (id, owned) in mOwned) if (owned.entity == obj.Entity) return .AlreadyOwned;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		PhysicsResolvedJoint2D resolved = default;
		PhysicsAuthoringError2D detail = .None;
		LastResolutionError = PhysicsJointResolution2D.Resolve(mScene,obj,out resolved,out detail);
		LastSettingsError = detail;
		if (LastResolutionError != .None) return .ResolutionFailed;
		mProvider = mScene.Physics2D; mGeneration = mScene.Bodies2D.WorldGeneration;
		uint32 joint = 0;
		LastCreationError = PhysicsJointCreation2D.Create(mScene,resolved.a,resolved.b,resolved.prepared,out joint);
		if (joint == 0) return .CreationFailed;
		Owned owned = .() { entity = obj.Entity, a = resolved.a, b = resolved.b,
			authored = obj.GetComponent<Joint2D>().Data, recovery = LastCreationError != .None,
			reference = .() { worldGeneration = mGeneration, assignment = ++mNextAssignment, joint = joint } };
		mOwned[joint] = owned;
		if (owned.recovery) return .RollbackPending;
		reference = owned.reference;
		mScene.World.Set<PhysicsOwnedJoint2D>(obj.Entity,.() { reference = reference, a = owned.a, b = owned.b });
		return .None;
	}

	void RemoveState(Owned owned)
	{
		if (!mScene.World.IsAlive(owned.entity)) return;
		let data = mScene.World.Get<PhysicsOwnedJoint2D>(owned.entity);
		if (data != null && data.reference == owned.reference) mScene.World.Remove<PhysicsOwnedJoint2D>(owned.entity);
	}

	PhysicsJointOwnershipError2D ReleaseOwned(Owned owned)
	{
		if (!Current) return .WorldChanged;
		let status = mProvider.JointStatus(owned.reference.joint);
		if (status < 0 || (status != 0 && !mProvider.DestroyJoint(owned.reference.joint)))
		{
			var retry = owned; retry.releasePending = true; mOwned[owned.reference.joint] = retry;
			return .ProviderFailure;
		}
		RemoveState(owned); mOwned.Remove(owned.reference.joint);
		return .None;
	}

	public PhysicsJointOwnershipError2D Release(PhysicsJointReference2D reference)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (!mOwned.TryGetValue(reference.joint,let owned) || owned.recovery || owned.reference != reference)
			return .InvalidReference;
		return ReleaseOwned(owned);
	}

	bool StillValid(Owned owned)
	{
		if (!mScene.World.IsAlive(owned.entity)) return false;
		let state = mScene.World.Get<PhysicsOwnedJoint2D>(owned.entity);
		if (state == null || state.reference != owned.reference || state.a != owned.a || state.b != owned.b) return false;
		let link = mScene.World.Get<ObjectLink>(owned.entity);
		let obj = link != null ? link.gameObject : null;
		PhysicsResolvedJoint2D resolved = default; PhysicsAuthoringError2D detail = .None;
		return PhysicsJointResolution2D.Resolve(mScene,obj,out resolved,out detail) == .None &&
			resolved.a == owned.a && resolved.b == owned.b && obj.GetComponent<Joint2D>().Data == owned.authored &&
			PhysicsJointCreation2D.ValidateEndpoints(mScene,owned.a,owned.b) == .None;
	}

	/// Retire invalid authored links/effective motion before body cleanup/solve. Edits cause release,
	/// never implicit recreation. Cleanup failure withholds the planar world step.
	public PhysicsJointOwnershipError2D Sweep(bool all = false)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		var error = PhysicsJointOwnershipError2D.None;
		let pending = scope List<Owned>();
		for (let (id, owned) in mOwned)
			if (all || owned.recovery || owned.releasePending || !StillValid(owned) || mProvider.JointStatus(id) != 1) pending.Add(owned);
		for (let owned in pending)
		{
			let result = ReleaseOwned(owned);
			if (error == .None) error = result;
		}
		return error;
	}

	/// Only whole-world retirement may abandon a failed native release.
	public void Retire()
	{
		Runtime.Assert(!mScene.World.IsDeferred);
		for (let (id, owned) in mOwned) RemoveState(owned);
		mOwned.Clear(); mProvider = null; mGeneration = 0;
		LastResolutionError = .None; LastSettingsError = .None; LastCreationError = .None;
	}
}

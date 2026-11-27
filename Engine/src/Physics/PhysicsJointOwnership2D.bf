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
		public PhysicsPreparedJoint2D prepared;
		public bool recovery, releasePending, controlsPending;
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
			authored = obj.GetComponent<Joint2D>().Data, prepared = resolved.prepared, recovery = LastCreationError != .None,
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

	/// Endpoint ownership must not depend on native automatic joint removal.
	/// Include private rollback entries and retain failed releases for retry.
	PhysicsJointOwnershipError2D ReleaseEndpoint(PhysicsBodyReference2D reference)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		let pending = scope List<Owned>();
		for (let (id, owned) in mOwned)
			if (owned.a == reference || owned.b == reference) pending.Add(owned);
		var error = PhysicsJointOwnershipError2D.None;
		for (let owned in pending)
		{
			let result = ReleaseOwned(owned);
			if (error == .None) error = result;
		}
		return error;
	}

	// Match in body-local coordinates, independent of rigid world movement.
	// Float TRS composition introduces roundoff; compare against the original
	// creation snapshot so repeated sub-tolerance edits cannot accumulate drift.
	static bool Near(float a, float b) => a.IsFinite && b.IsFinite &&
		Math.Abs((double)a-b) <= 1.0e-5 * Math.Max(1.0,Math.Max(Math.Abs((double)a),Math.Abs((double)b)));
	static bool Near(Vector2 a, Vector2 b) => Near(a.x,b.x) && Near(a.y,b.y);
	static bool SameGeometry(PhysicsPreparedJoint2D a, PhysicsPreparedJoint2D b)
	{
		if (!Near(a.frameA.position,b.frameA.position) || !Near(a.frameB.position,b.frameB.position)) return false;
		// Only fixed frames and slider axes consume orientation. Compare unit
		// directions rather than wrapped scalar angles (equivalent +/- pi).
		return (a.kind != .Fixed && a.kind != .Slider) || (Near(a.axisA,b.axisA) && Near(a.axisB,b.axisB));
	}

	static bool SameDefinition(Joint2DData a, Joint2DData b)
	{
		// Only hinge/slider controls can change in place. Endpoint, kind,
		// collision exclusion and construction settings still require retirement.
		if (a.kind != .Hinge && a.kind != .Slider) return a == b;
		var b;
		b.limitEnabled = a.limitEnabled; b.motorEnabled = a.motorEnabled;
		b.minimum = a.minimum; b.maximum = a.maximum;
		b.targetPosition = a.targetPosition; b.targetVelocity = a.targetVelocity;
		b.motorStiffness = a.motorStiffness; b.motorDamping = a.motorDamping; b.maxForce = a.maxForce;
		return a == b;
	}

	bool StillValid(Owned owned, out PhysicsResolvedJoint2D resolved)
	{
		resolved = default;
		if (!mScene.World.IsAlive(owned.entity)) return false;
		let state = mScene.World.Get<PhysicsOwnedJoint2D>(owned.entity);
		if (state == null || state.reference != owned.reference || state.a != owned.a || state.b != owned.b) return false;
		let link = mScene.World.Get<ObjectLink>(owned.entity);
		let obj = link != null ? link.gameObject : null;
		PhysicsAuthoringError2D detail = .None;
		return PhysicsJointResolution2D.Resolve(mScene,obj,out resolved,out detail) == .None &&
			resolved.a == owned.a && resolved.b == owned.b && SameDefinition(owned.authored,obj.GetComponent<Joint2D>().Data) &&
			SameGeometry(owned.prepared,resolved.prepared) &&
			PhysicsJointCreation2D.ValidateEndpoints(mScene,owned.a,owned.b) == .None;
	}

	/// Validate retained links/geometry/motion and synchronize live hinge/slider
	/// controls before solve. Failed configuration retains its assignment and
	/// withholds the planar step until current authored controls are confirmed.
	public PhysicsJointOwnershipError2D Sweep(bool all = false)
	{
		if (mScene.World.IsDeferred) return .DeferredWorld;
		if (mOwned.Count != 0 && !Current) return .WorldChanged;
		var error = PhysicsJointOwnershipError2D.None;
		// Configuration and release update the ledger; iterate a stable snapshot.
		let pending = scope List<Owned>();
		for (let (id, owned) in mOwned) pending.Add(owned);
		for (var owned in pending)
		{
			PhysicsResolvedJoint2D resolved = default;
			if (all || owned.recovery || owned.releasePending || !StillValid(owned,out resolved) ||
				mProvider.JointStatus(owned.reference.joint) != 1)
			{
				let result = ReleaseOwned(owned);
				if (error == .None) error = result;
				continue;
			}
			let data = mScene.World.Get<Joint2DData>(owned.entity);
			if (owned.controlsPending || *data != owned.authored)
			{
				// Remember uncertainty before calling the provider. Even an edit
				// reversal must retry after a failure that may have changed native state.
				owned.controlsPending = true; mOwned[owned.reference.joint] = owned;
				if (mProvider.ConfigureJoint(owned.reference.joint,resolved.prepared.controls) != .None)
				{
					if (error == .None) error = .ProviderFailure;
					continue;
				}
				owned.authored = *data; owned.controlsPending = false;
				mOwned[owned.reference.joint] = owned;
			}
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

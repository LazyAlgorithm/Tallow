using System;
using System.Collections;

namespace Tallow;

enum PhysicsPoseCoordinatorError
{
	None, NotPlaying, DeferredWorld, InvalidPolicy, OwnerUnavailable, InvalidPose,
	InvalidAngle, InvalidParent, ReadbackFailed, CommitFailed, FollowerFailed, MotionFailed,
	FollowerContactFailed
}

/// Shared-pose coordinator for scenes that run both physics dimensions.
///
/// One object may carry a 3D Rigidbody and a planar Rigidbody2D. Ownership is
/// resolved once per fixed tick from Transform.physicsPoseOwner, each authoritative
/// world integrates exactly once, and the selected world's readback is merged into
/// one shared Transform commit. The non-owner body is an effective kinematic
/// follower for its entire pose. A scene with no mixed objects keeps the legacy
/// 3D-only path unchanged.
class PhysicsPoseCoordinator
{
	class Entry
	{
		public uint32 objectId;
		public GameObject gameObject;
		public Rigidbody body3D;
		public Rigidbody2D body2D;
		public uint32 body3DId = uint32.MaxValue;
		public uint32 body2DId;
		public bool live3D, live2D;
		public PhysicsPosePolicy policy;
		public PhysicsPoseSource source;
		public PhysicsPoseSnapshot snapshot;
		public PhysicsPose merged;
		public bool hasMerged, frozen, seen;
		// Unwrapped planar angle history, kept across ticks so quaternion sign
		// changes do not flip the selected nearest representative.
		public bool hasAngle;
		public float angle;
		// The Transform version the planar world last consumed, so only external
		// edits teleport it, never this coordinator's own commit.
		public uint32 lastVersion2D;
		// Effective motion before the coordinator made a body a follower.
		public bool follower3D, follower2D;
		public PhysicsMotion motion3D = .Dynamic;
		public bool hasFollowerAngle2;
		public float followerAngle2;
		// A 3D follower's contact endpoints captured before this tick moves it, so
		// the peers it leaves or enters can be woken after the final refresh.
		public List<PhysicsBodyContact> beforeContacts = new .() ~ delete _;
		public bool hasBefore3D;
		public bool moved3D;
		// The last pose the coordinator gave this 3D follower, so an unchanged
		// follower is not touched again (which would wake what it supports).
		public PhysicsPose followerPose3D;
		public bool hasFollowerPose3D;
	}

	Scene mScene;
	Dictionary<uint32, Entry> mEntries = new .() ~
		{
			for (let entry in _)
				delete entry.value;
			delete _;
		};
	List<Entry> mActive = new .() ~ delete _;
	/// Live 3D bodies whose solver poses the coordinator owns. They are excluded
	/// from the legacy moving-body publication so only one writer touches each
	/// shared pose channel.
	public List<uint32> Coordinated3DBodies = new .() ~ delete _;
	public PhysicsPoseCoordinatorError LastError { get; private set; }
	public int Count => mActive.Count;

	public this(Scene scene) { mScene = scene; }

	/// The source this object resolved to on the last preparation, or Transform
	/// when it has no coordinated body.
	public PhysicsPoseSource Source(GameObject gameObject)
	{
		if (gameObject != null && mEntries.TryGetValue(gameObject.Id, let entry) && entry.seen)
			return entry.frozen ? .Transform : entry.source;
		return .Transform;
	}

	/// Forgets all resolved history. Called before a physics world is replaced.
	public void Retire()
	{
		for (let entry in mEntries.Values)
			delete entry;
		mEntries.Clear();
		mActive.Clear();
		Coordinated3DBodies.Clear();
		LastError = .None;
	}

	static PhysicsMotion CurrentMotion(Rigidbody body) => body.Data.isKinematic ? .Kinematic : .Dynamic;

	static bool SamePose(PhysicsPose a, PhysicsPose b)
	{
		let delta = a.position - b.position;
		if (delta.LengthSquared > 1.0e-12f) return false;
		return Math.Abs(Quaternion.Dot(a.rotation, b.rotation)) > 1.0f - 1.0e-6f;
	}

	PhysicsBodyReference2D BoundBody(GameObject gameObject)
	{
		if (!mScene.World.IsAlive(gameObject.Entity)) return default;
		let binding = mScene.World.Get<PhysicsBodyBinding2D>(gameObject.Entity);
		return binding != null ? binding.reference : default;
	}

	void ResolveEntry(Entry entry, GameObject gameObject)
	{
		let transform = gameObject.Transform;
		bool has3 = gameObject.HasComponent<Rigidbody>();
		bool has2 = gameObject.HasComponent<Rigidbody2D>();
		let rigidbody = gameObject.GetComponent<Rigidbody>();
		let collider3 = gameObject.GetComponent<Collider>();
		let rigidbody2 = gameObject.GetComponent<Rigidbody2D>();
		let collider2 = gameObject.GetComponent<Collider2D>();
		let binding = BoundBody(gameObject);
		let body2 = binding.body;
		// Only authored planar bodies take part; borrowed bodies bound to an
		// object without a Rigidbody2D are not this coordinator's pose channel.
		bool bound2 = has2 && body2 != 0 && mScene.Physics2D != null && mScene.Bodies2D.TryResolve(binding, ?) &&
			mScene.Physics2D.BodyStatus(body2) >= 0;
		bool body3 = has3 && rigidbody.HasBody;
		bool eligible3 = has3 && collider3 != null && rigidbody.enabled && collider3.Enabled;
		bool eligible2 = has2 && collider2.IsValid && rigidbody2.enabled && collider2.enabled;
		entry.gameObject = gameObject;
		entry.body3D = rigidbody;
		entry.body2D = rigidbody2;
		entry.body3DId = body3 ? rigidbody.BodyId : uint32.MaxValue;
		entry.body2DId = body2;
		entry.live3D = body3;
		entry.live2D = bound2;
		entry.policy = transform.physicsPoseOwner;
		entry.frozen = false;
		entry.source = .Transform;
		entry.snapshot = default;
		if (PhysicsPoseMath.Resolve(entry.policy, eligible2, eligible3, bound2, body3, out entry.source) != .None)
		{
			entry.frozen = true;
			entry.source = .Transform;
			if (LastError == .None) LastError = .OwnerUnavailable;
			return;
		}
		if (!entry.live2D && !entry.live3D)
		{
			entry.seen = false;
			return;
		}
		if (PhysicsPoseMath.CaptureTransform(transform, entry.hasAngle, entry.angle, out entry.snapshot) != .None)
		{
			entry.frozen = true;
			entry.source = .Transform;
			if (LastError == .None) LastError = .InvalidPose;
			return;
		}
		entry.hasAngle = true;
		entry.angle = entry.snapshot.angle;
	}

	/// Gathers current owners and prepares both worlds for one tick:
	/// planar Transform edits are captured once, and every non-owner body takes
	/// the effective kinematic follower role with a tick-start target.
	/// Returns true when the scene needs the coordinated (split) schedule.
	public bool Prepare(out PhysicsPoseCoordinatorError error)
	{
		error = .None;
		LastError = .None;
		mActive.Clear();
		Coordinated3DBodies.Clear();
		for (let entry in mEntries.Values)
			entry.seen = false;
		if (mScene.World.IsDeferred)
		{
			error = .DeferredWorld;
			return false;
		}
		if (!mScene.IsPlaying || mScene.Physics2D == null)
		{
			error = .NotPlaying;
			return false;
		}
		bool needsSplit = false;
		for (let gameObject in mScene.Objects)
		{
			if (gameObject == null || gameObject.IsDestroyed) continue;
			bool has3 = gameObject.HasComponent<Rigidbody>();
			bool has2 = gameObject.HasComponent<Rigidbody2D>();
			if (!has3 && !has2) continue;
			let rigidbody = gameObject.GetComponent<Rigidbody>();
			let binding = BoundBody(gameObject);
			bool bound2 = has2 && binding.body != 0 && mScene.Bodies2D.TryResolve(binding, ?) &&
				mScene.Physics2D.BodyStatus(binding.body) >= 0;
			bool body3 = has3 && rigidbody.HasBody;
			if (!bound2 && !body3) continue;
			Entry entry;
			if (!mEntries.TryGetValue(gameObject.Id, out entry))
			{
				entry = new Entry();
				entry.objectId = gameObject.Id;
				mEntries[gameObject.Id] = entry;
			}
			entry.seen = true;
			ResolveEntry(entry, gameObject);
			if (!entry.seen) continue;
			mActive.Add(entry);
			if (entry.live3D) Coordinated3DBodies.Add(entry.body3DId);
			// Any authored planar body or explicit policy changes how the legacy
			// 3D publication may write, so the coordinated schedule is required.
			if (entry.live2D || entry.policy != .Auto) needsSplit = true;
		}
		// Drop history for objects that no longer carry a coordinated body.
		let stale = scope List<uint32>();
		for (let entry in mEntries.Values)
			if (!entry.seen) stale.Add(entry.objectId);
		for (let id in stale)
		{
			delete mEntries[id];
			mEntries.Remove(id);
		}
		if (!needsSplit)
		{
			// A scene that stopped coordinating returns every follower to its
			// authored motion so the legacy path is exactly as before.
			for (let entry in mActive)
			{
				if (entry.follower3D)
				{
					mScene.Physics.[Friend]SetStepMotion(entry.body3DId, entry.motion3D);
					entry.follower3D = false;
				}
				if (entry.follower2D)
				{
					if (entry.live2D) mScene.Physics2D.SetMotion(entry.body2DId, entry.body2D.Data.bodyType);
					entry.follower2D = false;
				}
			}
			return false;
		}

		for (let entry in mActive)
		{
			if (entry.frozen) continue;
			// 3D body: owner simulates, every other source follows kinematically.
			// Repeated same-type motion calls are no-ops, so a recreated follower
			// body is taken back to its follow role without a transition.
			if (!entry.live3D)
				entry.follower3D = false;
			else
			{
				bool follow = entry.source != .Physics3D;
				if (follow)
				{
					if (!entry.follower3D)
					{
						entry.motion3D = CurrentMotion(entry.body3D);
						entry.hasFollowerPose3D = false;
					}
					if (mScene.Physics.[Friend]SetStepMotion(entry.body3DId, .Kinematic) != .None)
					{
						if (LastError == .None) LastError = .MotionFailed;
						continue;
					}
					entry.follower3D = true;
				}
				else if (entry.follower3D)
				{
					mScene.Physics.[Friend]SetStepMotion(entry.body3DId, entry.motion3D);
					entry.follower3D = false;
				}
			}
			if (!entry.live2D)
				entry.follower2D = false;
			else
			{
				bool follow = entry.source != .Physics2D;
				if (follow)
				{
					mScene.Physics2D.SetMotion(entry.body2DId, .Kinematic);
					entry.follower2D = true;
					mScene.Physics2D.SetKinematicTarget(entry.body2DId,
						.() { position = .(entry.snapshot.input.position.x, entry.snapshot.input.position.y), angle = entry.snapshot.angle });
				}
				else
				{
					if (entry.follower2D)
					{
						mScene.Physics2D.SetMotion(entry.body2DId, entry.body2D.Data.bodyType);
						entry.follower2D = false;
					}
					// A gameplay/network Transform edit teleports the owner before
					// the solve; the coordinator's own commit is acknowledged later,
					// so only real external edits reach here.
					let version = entry.gameObject.Transform.Version;
					if (version != entry.lastVersion2D)
					{
						entry.lastVersion2D = version;
						mScene.Physics2D.SetPose(entry.body2DId,
							.() { position = .(entry.snapshot.input.position.x, entry.snapshot.input.position.y), angle = entry.snapshot.angle });
					}
				}
			}
		}
		// Capture each 3D follower's endpoint set before the commit can move it;
		// after the final refresh the union wakes any sleeping peers it left or
		// entered. A provider that cannot probe leaves the follower unwoken rather
		// than transferring authority, and the failure is reported below.
		for (let entry in mActive)
		{
			entry.moved3D = false;
			entry.hasBefore3D = false;
			entry.beforeContacts.Clear();
			if (entry.frozen || !entry.live3D || entry.source == .Physics3D) continue;
			if (mScene.Physics.[Friend]ProbeStepContacts(entry.body3DId, entry.beforeContacts) >= 0)
				entry.hasBefore3D = true;
			else if (LastError == .None) LastError = .FollowerContactFailed;
		}
		if (LastError != .None) error = LastError;
		return true;
	}

	/// Reads back each owner's solver candidate, merges the shared channels once
	/// and publishes one Transform pose per object. Followers are then moved to
	/// the committed pose in both worlds without another integration.
	public PhysicsPoseCoordinatorError CommitAndRefresh(bool solved3D, bool stepped2D)
	{
		var error = PhysicsPoseCoordinatorError.None;
		for (let entry in mActive)
		{
			entry.hasMerged = false;
			if (entry.frozen) continue;
			PhysicsPose2D planar = default;
			PhysicsPose spatial = default;
			if (entry.source == .Physics2D)
			{
				if (!stepped2D || !mScene.Physics2D.GetPose(entry.body2DId, out planar))
				{
					error = .ReadbackFailed;
					continue;
				}
			}
			else if (entry.source == .Physics3D)
			{
				BodyState state = default;
				if (!solved3D || !mScene.Physics.[Friend]TryReadStepState(entry.body3DId, out state))
				{
					error = .ReadbackFailed;
					continue;
				}
				spatial.position = state.position;
				spatial.rotation = state.rotation;
				spatial.localScale = entry.snapshot.input.localScale;
			}
			if (PhysicsPoseMath.Merge(entry.snapshot, entry.source, planar, spatial, out entry.merged) != .None)
			{
				error = .InvalidPose;
				continue;
			}
			entry.hasMerged = true;
			if (entry.source != .Transform && !SamePose(entry.snapshot.input, entry.merged))
			{
				if (PhysicsPoseMath.CommitTransform(entry.gameObject.Transform, entry.merged) != .None)
				{
					entry.hasMerged = false;
					error = .CommitFailed;
				}
			}
		}
		// Followers observe the committed pose. 3D followers are refreshed in the
		// solved phase; planar followers after their solve, without integrating.
		for (let entry in mActive)
		{
			if (entry.frozen || !entry.hasMerged) continue;
			if (solved3D && entry.live3D && entry.source != .Physics3D)
			{
				// Only a follower at a different pose is moved again; an unchanged
				// kinematic body must keep its contacts (and sleeping supported
				// bodies) untouched. The tracked pose also repositions a follower on
				// an ownership transition even when its Transform did not change.
				entry.moved3D = false;
				bool needsMove = !entry.hasFollowerPose3D || !SamePose(entry.followerPose3D, entry.merged);
				if (needsMove)
				{
					if (!mScene.Physics.[Friend]SetStepFollowerPose(entry.body3DId, entry.merged.position, entry.merged.rotation))
						error = .FollowerFailed;
					else
					{
						entry.followerPose3D = entry.merged;
						entry.hasFollowerPose3D = true;
						entry.moved3D = true;
					}
				}
			}
			if (stepped2D && entry.live2D && entry.source != .Physics2D)
			{
				PhysicsPoseSnapshot planar = default;
				if (PhysicsPoseMath.Capture(entry.merged, entry.hasFollowerAngle2, entry.followerAngle2, out planar) != .None)
				{
					error = .FollowerFailed;
					continue;
				}
				entry.hasFollowerAngle2 = true;
				entry.followerAngle2 = planar.angle;
				mScene.Physics2D.SetPose(entry.body2DId,
					.() { position = .(planar.input.position.x, planar.input.position.y), angle = planar.angle });
			}
		}
		return error;
	}

	/// After the solved-phase follower refresh and before the step completes,
	/// wake the sleeping peers a moved 3D follower left or entered and invalidate
	/// its cached contacts for the next integration. Never integrates twice.
	/// A failure leaves authority with the committed pose and is reported for the
	/// next tick's ordinary solves.
	public PhysicsPoseCoordinatorError RefreshFollowerContacts()
	{
		var error = PhysicsPoseCoordinatorError.None;
		for (let entry in mActive)
		{
			if (entry.frozen || !entry.live3D || entry.source == .Physics3D || !entry.moved3D) continue;
			if (entry.hasBefore3D)
			{
				let after = scope List<PhysicsBodyContact>();
				if (mScene.Physics.[Friend]ProbeStepContacts(entry.body3DId, after) < 0 ||
					mScene.Physics.[Friend]WakeStepContactPeers(entry.beforeContacts, after) < 0)
					error = .FollowerContactFailed;
			}
			if (!mScene.Physics.[Friend]InvalidateStepContacts(entry.body3DId))
				error = .FollowerContactFailed;
		}
		if (error != .None && LastError == .None) LastError = error;
		return error;
	}

	/// Acknowledges exactly the pose this coordinator committed, so the next
	/// preparation does not mistake it for a late gameplay edit. A failed commit
	/// stays unacknowledged for the next tick.
	public void Acknowledge()
	{
		for (let entry in mActive)
		{
			if (entry.frozen) continue;
			let transform = entry.gameObject.Transform;
			if (entry.live3D && entry.hasMerged)
				mScene.Physics.[Friend]AcknowledgeStepTransform(entry.body3DId, transform.Version);
			if (entry.live2D)
				entry.lastVersion2D = transform.Version;
		}
	}
}

using System;
using System.Collections;

namespace Tallow;

enum PhysicsPoseCoordinatorError
{
	None, NotPlaying, DeferredWorld, InvalidPolicy, OwnerUnavailable, InvalidPose,
	InvalidAngle, InvalidParent, ReadbackFailed, CommitFailed, FollowerFailed, MotionFailed,
	FollowerContactFailed, UnsupportedProvider, ContactCaptureFailed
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
		// Whether this object resolved an owner on an earlier tick, so an owner swap
		// is distinguished from first sight (whose body creation already advanced
		// the shared generation). planarSynced marks a planar body that actually
		// holds the tick's shared pose, so only real commits are acknowledged.
		public bool hasResolved, planarSynced;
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
		// The planar follower's contact peers captured before this tick moves it,
		// so the sleeping bodies it leaves or enters can be woken after the
		// post-solve narrow-phase refresh. The last committed planar follower pose
		// keeps an unchanged follower from touching what it supports.
		public List<uint32> beforePeers2D = new .() ~ delete _;
		public bool hasBefore2D, moved2D;
		public PhysicsPose2D followerPose2D;
		public bool hasFollowerPose2D;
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

	/// Whether this object's planar body is currently an effective kinematic
	/// follower, so the shared commit (not the planar solver) drives its pose.
	/// Authored joints touching it still exist but cannot direct that motion.
	public bool IsPlanarFollower(GameObject gameObject)
	{
		if (gameObject == null)
			return false;
		Entry entry;
		if (!mEntries.TryGetValue(gameObject.Id, out entry))
			return false;
		return entry.seen && !entry.frozen && entry.follower2D;
	}

	/// Forgets all resolved history. Called before a physics world is replaced.
	public void Retire()
	{
		if (mScene.Physics != null)
			mScene.Physics.[Friend]SetCoordinatedContacts(false);
		for (let entry in mEntries.Values)
			delete entry;
		mEntries.Clear();
		mActive.Clear();
		Coordinated3DBodies.Clear();
		LastError = .None;
	}

	/// Coordinator-only: reconciles the final follower geometry with the swept
	/// solver events once per coordinated tick, after every follower refresh and
	/// before contact dispatch. Scenes that keep the legacy 3D path, or providers
	/// without the ordered stream, report nothing and dispatch stays legacy.
	public PhysicsPoseCoordinatorError CaptureContacts()
	{
		if (mScene.Physics == null || !mScene.Physics.CoordinatedContactsEnabled)
			return .None;
		let error = mScene.Physics.[Friend]CaptureCoordinatedContacts();
		return error == .None ? .None : .ContactCaptureFailed;
	}

	static PhysicsMotion CurrentMotion(Rigidbody body) => body.Data.isKinematic ? .Kinematic : .Dynamic;

	static bool SamePose(PhysicsPose a, PhysicsPose b)
	{
		let delta = a.position - b.position;
		if (delta.LengthSquared > 1.0e-12f) return false;
		return Math.Abs(Quaternion.Dot(a.rotation, b.rotation)) > 1.0f - 1.0e-6f;
	}

	static bool SamePose2D(PhysicsPose2D a, PhysicsPose2D b)
	{
		let delta = a.position - b.position;
		if (delta.LengthSquared > 1.0e-12f) return false;
		// Angles use the unwrapped representative kept across ticks, so a direct
		// difference is safe and a full turn is a real change.
		return Math.Abs(a.angle - b.angle) <= 1.0e-6f;
	}

	/// Snapshot a planar body's current nonsensor contact peers before the tick
	/// moves it. Returns the peer count, or -1 when the provider cannot read them.
	int32 ProbePlanarPeers(uint32 body, List<uint32> peers)
	{
		peers.Clear();
		let count = mScene.Physics2D.ProbeBodyContacts(body, .());
		if (count <= 0) return count;
		let buffer = scope PhysicsContactPeer2D[count];
		if (mScene.Physics2D.ProbeBodyContacts(body, .(buffer.Ptr, count)) != count) return -1;
		for (let peer in buffer) peers.Add(peer.body);
		return count;
	}

	/// Wake one contact peer of a moved planar body if it is a live dynamic body.
	/// Stale snapshots and non-dynamics are skipped without a diagnostic.
	PhysicsPoseCoordinatorError WakePlanarPeer(Entry entry, uint32 peer)
	{
		if (peer == 0 || peer == entry.body2DId) return .None;
		let status = mScene.Physics2D.BodyStatus(peer);
		if (status < 0) return .None;
		if ((status & 4) == 0) return .None;
		return mScene.Physics2D.WakeBody(peer) ? .None : .FollowerContactFailed;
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
		let binding = BoundBody(gameObject);
		let body2 = binding.body;
		// Only authored planar bodies take part; borrowed bodies bound to an
		// object without a Rigidbody2D are not this coordinator's pose channel.
		bool bound2 = has2 && body2 != 0 && mScene.Physics2D != null && mScene.Bodies2D.TryResolve(binding, ?) &&
			mScene.Physics2D.BodyStatus(body2) >= 0;
		bool body3 = has3 && rigidbody.HasBody;
		bool eligible3 = has3 && collider3 != null && rigidbody.enabled && collider3.Enabled;
		bool eligible2 = has2 && rigidbody2.enabled;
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
		// A mixed owner whose 3D body would be a follower needs the provider's
		// follower contact refresh; without it the shared commit would move a body
		// whose sleepers and cached contacts it cannot update. Refuse that shared
		// pose explicitly (freeze the Transform authority) rather than coordinate
		// two worlds over stale contacts. Rapier3D is such a provider.
		if (entry.live3D && entry.live2D && entry.source != .Physics3D &&
			mScene.Physics != null && !mScene.Physics.SupportsFollowerContactRefresh)
		{
			entry.frozen = true;
			entry.source = .Transform;
			if (LastError == .None) LastError = .UnsupportedProvider;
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
			if (mScene.Physics != null)
				mScene.Physics.[Friend]SetCoordinatedContacts(false);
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
			// The authority resolved on the previous tick, before this one resets it.
			PhysicsPoseSource previous = entry.frozen ? .Transform : entry.source;
			ResolveEntry(entry, gameObject);
			if (!entry.seen) continue;
			PhysicsPoseSource effective = entry.frozen ? .Transform : entry.source;
			if (entry.hasResolved && effective != previous)
			{
				// Authority moved between a solver and/or Transform without necessarily
				// changing an effective motion class (a kinematic owner can become a
				// kinematic follower), so exact/rollback history must be reset here.
				if (mScene.Physics != null) mScene.Physics.[Friend]InvalidateStepHistory();
			}
			entry.hasResolved = true;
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
					mScene.Physics.[Friend]SetStepFollower(entry.body3DId, false);
					entry.follower3D = false;
				}
				if (entry.follower2D)
				{
					if (entry.live2D) mScene.Physics2D.SetMotion(entry.body2DId, entry.body2D.Data.bodyType);
					entry.follower2D = false;
				}
			}
			if (mScene.Physics != null)
				mScene.Physics.[Friend]SetCoordinatedContacts(false);
			return false;
		}
		// The ordered stream must start before this tick's solve. A provider that
		// cannot stream keeps the legacy dispatch; the policy in the evidence says
		// its post-solve follower contacts are not reconciled.
		if (mScene.Physics != null)
			mScene.Physics.[Friend]SetCoordinatedContacts(true);

		for (let entry in mActive)
		{
			// This tick's planar movement is decided below; clear last tick's.
			entry.moved2D = false;
			entry.hasBefore2D = false;
			entry.beforePeers2D.Clear();
			if (entry.frozen) continue;
			// 3D body: owner simulates, every other source follows kinematically.
			// Repeated same-type motion calls are no-ops, so a recreated follower
			// body is taken back to its follow role without a transition.
			if (!entry.live3D)
				entry.follower3D = false;
			else if (entry.source != .Physics3D)
			{
				if (!entry.follower3D)
				{
					entry.motion3D = CurrentMotion(entry.body3D);
					entry.hasFollowerPose3D = false;
				}
				if (mScene.Physics.[Friend]SetStepMotion(entry.body3DId, .Kinematic) != .None)
				{
					// The 3D channel could not take the follower role this tick. Report
					// it and prepare the other channel anyway: the shared commit still
					// owns this pose, so no authority moves to the non-follower body.
					if (LastError == .None) LastError = .MotionFailed;
					mScene.Physics.[Friend]SetStepFollower(entry.body3DId, entry.follower3D);
				}
				else
				{
					// Gameplay forces/velocities to a follower are refused with a typed
					// non-authoritative error instead of being discarded by this commit.
					mScene.Physics.[Friend]SetStepFollower(entry.body3DId, true);
					entry.follower3D = true;
				}
			}
			else if (entry.follower3D)
			{
				let restored = mScene.Physics.[Friend]SetStepMotion(entry.body3DId, entry.motion3D);
				// If the authored motion could not be restored the body is still
				// driven as a follower, so keep refusing its gameplay actions and
				// retry the restore on the next tick instead of forgetting it.
				mScene.Physics.[Friend]SetStepFollower(entry.body3DId, restored != .None);
				if (restored == .None)
					entry.follower3D = false;
				else if (LastError == .None) LastError = .MotionFailed;
			}
			// 2D body: the owner simulates; every other source follows the shared
			// commit. A refusal is reported without touching the other channel.
			if (!entry.live2D)
				entry.follower2D = false;
			else if (entry.source != .Physics2D)
			{
				// A body that has just become a follower repositions from its
				// current commit even if that pose matches an older follow role.
				if (!entry.follower2D) entry.hasFollowerPose2D = false;
				if (!mScene.Physics2D.SetMotion(entry.body2DId, .Kinematic))
				{
					// The body keeps its authored motion; the post-solve follower
					// refresh still publishes the shared pose, so do not claim the role.
					if (LastError == .None) LastError = .MotionFailed;
				}
				else
				{
					entry.follower2D = true;
					if (!mScene.Physics2D.SetKinematicTarget(entry.body2DId,
						.() { position = .(entry.snapshot.input.position.x, entry.snapshot.input.position.y), angle = entry.snapshot.angle }) &&
						LastError == .None)
						LastError = .MotionFailed;
				}
			}
			else
			{
				if (entry.follower2D)
				{
					// A failed restore is retried next tick; keeping the follower role
					// also keeps IsPlanarFollower's joint authority diagnostic honest.
					if (mScene.Physics2D.SetMotion(entry.body2DId, entry.body2D.Data.bodyType))
						entry.follower2D = false;
					else if (LastError == .None) LastError = .MotionFailed;
				}
				// A gameplay/network Transform edit teleports the owner before the
				// solve; the coordinator's own commit is acknowledged later, so only
				// real external edits reach here. A refused teleport keeps the edit
				// pending (its version is not stamped) so the next tick retries it.
				let version = entry.gameObject.Transform.Version;
				if (version != entry.lastVersion2D)
				{
					PhysicsPose2D target = .() { position = .(entry.snapshot.input.position.x, entry.snapshot.input.position.y), angle = entry.snapshot.angle };
					// The teleport can take support away from a sleeping body, so
					// remember what this owner touched before it moves and wake the
					// union after the post-solve refresh below.
					bool probed = ProbePlanarPeers(entry.body2DId, entry.beforePeers2D) >= 0;
					if (probed)
						entry.hasBefore2D = true;
					else if (LastError == .None) LastError = .FollowerContactFailed;
					if (mScene.Physics2D.SetPose(entry.body2DId, target))
					{
						entry.lastVersion2D = version;
						if (entry.body2D.Data.bodyType == .Dynamic) mScene.Bodies2D.Teleports++;
						entry.moved2D = probed;
					}
					else
					{
						entry.beforePeers2D.Clear();
						entry.hasBefore2D = false;
						if (LastError == .None) LastError = .MotionFailed;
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
		// The same for a planar follower: its pre-move peers are the sleeping
		// bodies the post-solve refresh may need to wake when it leaves them.
		for (let entry in mActive)
		{
			if (entry.frozen || !entry.live2D || entry.source == .Physics2D) continue;
			if (ProbePlanarPeers(entry.body2DId, entry.beforePeers2D) >= 0)
				entry.hasBefore2D = true;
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
		// Lockstep: scripts read Transforms, so they hold the body's pose to the last bit on every machine.
		let exact2D = mScene.Network != null && mScene.Network.Lockstep;
		for (let entry in mActive)
		{
			entry.hasMerged = false;
			entry.planarSynced = false;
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
			if (entry.source != .Transform && ((exact2D && entry.source == .Physics2D) || !SamePose(entry.snapshot.input, entry.merged)))
			{
				if (PhysicsPoseMath.CommitTransform(entry.gameObject.Transform, entry.merged) != .None)
				{
					entry.hasMerged = false;
					error = .CommitFailed;
				}
			}
			// A planar owner holds the committed pose exactly when its readback and
			// commit succeeded; only that may acknowledge the Transform version.
			if (entry.source == .Physics2D) entry.planarSynced = entry.hasMerged;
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
				PhysicsPose2D target = .() { position = .(planar.input.position.x, planar.input.position.y), angle = planar.angle };
				// An unchanged follower is not repositioned: moving the same pose
				// would disturb the sleeping bodies it supports without cause.
				entry.moved2D = false;
				if (!entry.hasFollowerPose2D || !SamePose2D(entry.followerPose2D, target))
				{
					if (!mScene.Physics2D.SetPose(entry.body2DId, target))
						error = .FollowerFailed;
					else
					{
						entry.followerPose2D = target;
						entry.hasFollowerPose2D = true;
						entry.moved2D = true;
						entry.planarSynced = true;
					}
				}
				else entry.planarSynced = true;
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

	/// After the post-solve narrow-phase refresh, wakes the sleeping dynamic
	/// bodies a moved planar follower or teleported planar owner left or entered.
	/// This is the planar counterpart of RefreshFollowerContacts: the 2D world
	/// has no separate contact cache to invalidate, so the refresh step already
	/// recomputed the narrow phase and only the sleepers remain. Never integrates
	/// and never transfers authority; failures leave the committed pose intact.
	public PhysicsPoseCoordinatorError RefreshPlanarFollowerContacts()
	{
		var error = PhysicsPoseCoordinatorError.None;
		for (let entry in mActive)
		{
			if (entry.frozen || !entry.live2D || !entry.moved2D) continue;
			let after = scope List<uint32>();
			if (ProbePlanarPeers(entry.body2DId, after) < 0)
			{
				error = .FollowerContactFailed;
				continue;
			}
			// The union of the peers it touched before and after the move: the
			// departed support wakes what it left, and an entered body wakes too.
			for (let peer in after)
				if (WakePlanarPeer(entry, peer) != .None) error = .FollowerContactFailed;
			if (entry.hasBefore2D)
				for (let peer in entry.beforePeers2D)
					if (WakePlanarPeer(entry, peer) != .None) error = .FollowerContactFailed;
		}
		if (error != .None && LastError == .None) LastError = error;
		return error;
	}

	/// The network put this object's planar body and Transform in the same place: not an edit to apply again.
	public void AcknowledgePlanar(GameObject gameObject)
	{
		if (mEntries.TryGetValue(gameObject.Id, let entry))
			entry.lastVersion2D = gameObject.Transform.Version;
	}

	/// Puts every object a planar body moves where the body is: the 2D world was restored to another moment.
	public void PublishPlanar()
	{
		static int Depth(GameObject object)
		{
			int depth = 0;
			for (var at = object.Transform.Parent; at != null; at = at.Parent)
				depth++;
			return depth;
		}
		let objects = scope List<(int depth, GameObject object)>();
		for (let component in mScene.Components<Rigidbody2D>(.. scope .()))
		{
			let object = component.GameObject;
			let body = NetBody(object);
			if (component.Data.bodyType != .Static && body.IsPlanar && body.HasBody)
				objects.Add((Depth(object), object));
		}
		// Moving a parent moves its children.
		objects.Sort(scope (a, b) => a.depth <=> b.depth);
		for (let entry in objects)
		{
			let state = NetBody(entry.object).State;
			entry.object.Transform.SetPositionAndRotation(state.position, state.rotation);
		}
		for (let entry in objects)
			AcknowledgePlanar(entry.object);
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
			// Only a planar body that actually holds this tick's shared pose consumes
			// the version; a failed teleport or follower refresh stays pending so the
			// next tick retries it instead of treating the edit as acknowledged.
			if (entry.live2D && entry.planarSynced)
				entry.lastVersion2D = transform.Version;
		}
	}
}

using System;
using System.Collections;
using Stampede2D;
using Stampede2D.Bodies;
using Stampede2D.Colliders;

namespace Tallow;

/// One Stampede2D world behind Tallow's planar contract.
///
/// Body handles are Stampede's own body tokens: its TokenSource is process-wide, monotonic and
/// nonzero, so a token of another world, a destroyed body or an earlier play run is never in mBodies.
class Stampede2DPhysicsWorld : PhysicsWorld2D
{
	struct Collider
	{
		public ShapeId shape;
		/// Zero for edge chains, whose mass is body additional mass instead of density.
		public float area, mass;
		/// Farthest extent from the body origin, bounding mass edits against inertia overflow.
		public double reach;
		/// Last applied values: equal-value edits must not wake the body.
		public float friction, restitution;
		public uint32 membership, mask;
		public CombineRule frictionCombine, restitutionCombine;
		public bool sensor;
		/// Slot 0 of an empty body: the hidden disc carrying the body's own mass. It touches nothing.
		public bool reserved;
	}

	class Body
	{
		public BodyId id;
		public List<uint32> joints = new .() ~ delete _;
		/// Indexed by Tallow collider index, which equals Stampede's per-body collider index.
		public List<Collider> colliders = new .() ~ delete _;
	}

	PhysicsBackend2D mProvider;
	Stampede2D.PhysicsWorld mWorld ~ delete _;
	Stampede2DJobExecutor mExecutor ~ delete _;
	Dictionary<uint32, Body> mBodies = new .() ~ DeleteDictionaryAndValues!(_);
	/// A body or collider was added since the last Step (RefreshContacts must refuse).
	bool mInsertPending;

	public this(PhysicsBackend2D provider, int32 workers = 0)
	{
		mProvider = provider;
		mWorld = new .(workers);
	}

	public override PhysicsBackend2D BackendProvider => mProvider;

	public bool Configure()
	{
		mWorld.useWorldBounds = false;
		mWorld.reportFixedPairs = true;
		// Automatic CCD against fixed geometry; other pairs require exactly one dynamic bullet.
		// Prescribed targets keep their poses, and swept sensors only report transitions.
		mWorld.fixedOnlyAutomaticCcd = true;
		mWorld.gravity = .(0, -9.81f);
		var settings = Solver(ProjectConfig.Physics2DSolver);
		settings.internalEdgeRemoval = mWorld.solverSettings.internalEdgeRemoval;
		settings.speculativeDistance = mWorld.solverSettings.speculativeDistance;
		// At the default 0.25 a resting body with restitution >= 0.5 never sleeps.
		settings.restitutionThreshold = 1;
		let threads = ThreadsOverride >= 0 ? ThreadsOverride : ProjectConfig.Physics2DThreads;
		if (threads >= 2)
		{
			mExecutor = new .(threads);
			mWorld.SetJobExecutor(mExecutor);
		}
		return mWorld.SetSolverSettings(settings);
	}

	/// The solver settings of a project profile; see Physics2DSolver.
	public static SolverSettings Solver(Physics2DSolver profile)
	{
		switch (profile)
		{
		case .Standard: return .();
		case .Balanced: return SolverSettings.Balanced;
		case .Fast: var fast = SolverSettings.Balanced; fast.positionIterations = 1; return fast;
		case .HighQuality: return SolverSettings.HighQuality;
		}
	}

	static bool Finite(float v) => Math.Abs(v) <= float.MaxValue;
	static bool Finite(Vector2 v) => Finite(v.x) && Finite(v.y);
	static bool Positive(float v) => v > 0 && v <= float.MaxValue;
	static bool NonNegative(float v) => v >= 0 && v <= float.MaxValue;
	static Vector2D ToStampede(Vector2 v) => .(v.x, v.y);

	Body Find(uint32 token) => mBodies.TryGetValue(token, let body) ? body : null;

	public override bool SetGravity(Vector2 gravity)
	{
		if (!Finite(gravity)) return false;
		mWorld.gravity = ToStampede(gravity);
		return true;
	}

	public override bool Step(float deltaTime)
	{
		if (!Positive(deltaTime) || !ApplyJointControls()) return false;
		WakeInsertedContactPeers();
		mWorld.Step(deltaTime);
		mInsertPending = false;
		PublishStepContacts();
		return true;
	}

	/// Query structures only: pending-insert state, events and sleep are untouched.
	public override bool PrepareQueries()
	{
		mWorld.PrepareQueries();
		return true;
	}

	public override bool GetPose(uint32 body, out PhysicsPose2D pose)
	{
		pose = default;
		let found = Find(body);
		if (found == null) return false;
		if (!mWorld.TryGetPosition(found.id, let position)) return false;
		if (!mWorld.TryGetRotation(found.id, let angle)) return false;
		pose.position = .(position.x, position.y);
		pose.angle = angle;
		return true;
	}

	public override bool SetPose(uint32 body, PhysicsPose2D pose)
	{
		let found = Find(body);
		if (found == null || !Finite(pose.position) || !Finite(pose.angle)) return false;
		mWorld.SetPose(found.id, ToStampede(pose.position), pose.angle);
		mWorld.WakeBody(found.id);
		WakeSleepingContacts(found);
		return true;
	}
}

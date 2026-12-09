using System;
using System.Collections;
using System.Diagnostics;
using System.Threading;
using Stampede2D.Globals;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Deformables;
using Stampede2D.Joints;
using Stampede2D.Serialization;
using Stampede2D.Threading;

namespace Stampede2D;

public enum WorldBoundsMode : uint8
{
	Clamp,
	Unbounded
}

// Thread-safety contract: the thread that owns a world (normally the main thread)
// makes every call on it - mutators, queries and state calls. Step() may instead
// run on another thread or inside a host job, as long as nothing else touches the
// world until it returns and the host synchronizes that hand-off. Separate worlds
// are independent. Results never depend on the worker count or the executor.
public class PhysicsWorld
{
#if !STAMPEDE_NO_THREADS
	private volatile bool running = false;
	private Thread simThread ~ delete _;
#endif
	private Monitor syncMonitor = new .() ~ delete _;

	private ShapeStorage shapes = new .() ~ delete _;
	private BodyStorage storage ~ delete _;

	// Joint framework: deterministic meta/pool storage, the shared constraint-row
	// solver and the per-tick break-event buffer.
	private JointStorage joints ~ delete _;
	private JointSolver jointSolver = new .() ~ delete _;
	private JointEventBuffer jointEvents = new .() ~ delete _;

	// Combined contact + joint coloring input, rebuilt every tick in assembly
	// order (all contacts by pair key, then all active joints by type/index).
	private List<ConstraintItem> coloringItems = new .() ~ delete _;

	private CommandQueue commands = new .() ~ delete _;
	private List<uint8> snapshotBuffer = new .() ~ delete _;
	private BroadphaseTree treeBroadphase = new .() ~ delete _;

	// Tree used for AABB/ray/shape candidate queries.
	public BroadphaseTree BroadphaseQueries => treeBroadphase;

	// Persistent worker pool. It is created in the constructor (or recreated by
	// SetWorkerCount()) and every parallel stage of Step() dispatches into it.
	// workerCount == 0 selects the deterministic inline parity mode.
	private JobSystem jobs ~ delete _;

	// One reusable manifold list per narrowphase slice. A slice is a contiguous
	// range of broadphase candidate pairs; slices are merged in slice order, so
	// the manifold order never depends on which worker ran which slice. Slicing
	// also keeps every pair output in its own consecutive, disjoint region.
	private List<List<ContactManifold>> workerManifolds = new .() ~ delete _;
	private List<int> sliceStarts = new .() ~ delete _;

	// Every solid manifold of the current tick, in broadphase pair order. The
	// solver resolves them after narrowphase so all velocity iterations see the
	// same constraint set.
	private List<ContactManifold> stepManifolds = new .() ~ delete _;

	// Deterministic greedy coloring of stepManifolds for the per-color parallel
	// velocity and NGS solvers.
	private ConstraintGraph constraintGraph = new .() ~ delete _;

	// Solver block index range per color. Blocks are stored color-major, so one
	// DispatchRange call covers exactly one color batch.
	private List<int> colorBlockStarts = new .() ~ delete _;

	private ImpulseSolver solver = new .() ~ delete _;

	// Reusable per-tick contact/sensor event buffers, cleared at the start of each
	// Step() and filled during the serial manifold merge.
	private PhysicsEventBuffer eventBuffer = new .() ~ delete _;

	// Warm-start manifolds from the previous tick, keyed by
	// ContactManifold.ComputeCacheKey(pairKey, subKey). The solver only ever does
	// point lookups here; iteration order never affects physics. Snapshot restore
	// rebuilds it from warmStartImpulses.
	public Dictionary<uint64, ContactManifold> manifoldCache = new .() ~ delete _;

	// Flat, deterministic mirror of manifoldCache used by PhysicsSnapshot (and
	// the state hash format's rollback story): one entry per contact point.
	public List<WarmStartImpulse> warmStartImpulses = new .() ~ delete _;

	// Reusable union-find scratch for island sleep. Contact-connected bodies
	// share an island, and an island only sleeps when every member has been at
	// rest for TimeToSleep, so wake-on-touch can never keep re-waking the part of
	// a settled pile that happened to fall asleep a tick earlier.
	private List<int> sleepParents = new .() ~ delete _;
	private List<float> sleepRootTimers = new .() ~ delete _;

	// Islands containing a motor/limit/spring joint are pinned awake even after
	// every member has rested.
	private List<bool> sleepPinnedRoots = new .() ~ delete _;

	// Which dynamic bodies were already awake when the tick's contacts are merged.
	// A body woken by wake-on-touch earlier in the same merge was not integrated
	// this tick and must not be allowed to wake further neighbours (that is what
	// walked a whole settled pile awake, one contact ring at a time).
	private List<bool> awakeAtMerge = new .() ~ delete _;
	private int awakeRevision;

	private uint64 tickCount = 0;

	// Diagnostic cumulative break count (not serialized, not hashed).
	private int totalJointBreakCount = 0;

	private Stopwatch stopwatch = new .() ~ delete _;
	private double lastStepTime = 0.0;

	// Clamp pulls every dynamic body inside worldBounds (SetWorldBounds selects it).
	// Unbounded (the default) never clamps; a body whose position leaves
	// +/-maxCoordinate on either axis (or goes non-finite) gets BodyFlags.OutOfWorld,
	// zero velocity, and is dropped from the broadphase and integration.
	// Precision: float has 24 mantissa bits, so spacing is ~0.004 m at 50 000 m and
	// ~0.008 m at 100 000 m (vs 1e-6 m near the origin). That is above LinearSlop
	// (0.005 m), so contact stacking gets noisy past ~30 000 m; keep gameplay near
	// the origin (re-center the level) and treat maxCoordinate as a safety net.
	public WorldBoundsMode worldBoundsMode = .Unbounded;
	public float maxCoordinate = 100000.0f;
	public AABB worldBounds = .(.(0.0f, 0.0f), .(16.0f, 12.0f));
	public bool useWorldBounds = true;

	// Report contacts, sensors and pair events for pairs with a kinematic body and
	// no dynamic one (nothing is solved). Off by default. Not part of saved state:
	// set it the same on every world that replays or restores.
	public bool reportFixedPairs;

	// Per-world simulation settings. PhysicsSettings supplies the defaults for a
	// new world, but gravity and the fixed timestep can be retuned per world so
	// two games (or a 2D/3D pair) never share a global value. Step(float) still
	// accepts an explicit timestep for variable-step callers.
	private Vector2D worldGravity = .(0.0f, PhysicsSettings.GravityConstant);
	private float stepDeltaTime = PhysicsSettings.DeltaTime;

	// World gravity in m/s^2, applied as an acceleration to every dynamic body.
	// Rigidbody.gravityScale / gravityMultiplier scales it per body.
	public Vector2D gravity
	{
		get
		{
			using (syncMonitor.Enter())
				return worldGravity;
		}
		set
		{
			using (syncMonitor.Enter())
			{
				if (IsFinite(value.x) && IsFinite(value.y))
					worldGravity = value;
				else
					Report(.NonFiniteValue, "gravity ignored: non-finite");
			}
		}
	}

	// Fixed timestep used by Step() (the no-argument overload) and Simulate().
	public float fixedDeltaTime
	{
		get
		{
			using (syncMonitor.Enter())
				return stepDeltaTime;
		}
		set
		{
			using (syncMonitor.Enter())
			{
				if (!IsPositive(value))
					Report(.InvalidTimeStep, "fixedDeltaTime must be positive and finite; default used");
				stepDeltaTime = IsPositive(value) ? value : PhysicsSettings.DeltaTime;
			}
		}
	}

	// Convenience view of fixedDeltaTime as steps per second.
	public float tickRate
	{
		get
		{
			using (syncMonitor.Enter())
				return 1.0f / stepDeltaTime;
		}
		set
		{
			using (syncMonitor.Enter())
			{
				if (!IsPositive(value))
					Report(.InvalidTimeStep, "tickRate must be positive and finite; default used");
				stepDeltaTime = IsPositive(value) ? 1.0f / value : PhysicsSettings.DeltaTime;
			}
		}
	}

	// Each worker receives this many narrowphase slices so the pool's chunked
	// range claiming still spreads candidate pairs across threads.
	private const int SlicesPerWorker = 8;

	// Upper bound on reusable slice lists, which keeps the per-slice buffers
	// bounded on machines with very many cores.
	private const int MaxManifoldSlices = 512;

	// Initial capacity of each slice list, so the zero-allocation steady state is
	// reached immediately instead of growing every slice on its first contact.
	private const int SliceListReserve = 8;

	// workerCount is the thread budget besides the caller of Step(): -1 selects the
	// automatic "logical CPUs - 1" pool; 0 selects the deterministic inline mode.
	public this(int32 workerCount = -1)
	{
		storage = new .(shapes);
		joints = new .(storage);
		solver.jointSolver = jointSolver;
		jobs = new .(ResolveWorkerCount(workerCount));
		ResetSlices();
	}

	public int32 WorkerCount => jobs.WorkerCount;

	// Replaces the worker pool, which is only safe between steps. Existing bodies
	// and contacts are untouched; only how the parallel stages are spread changes.
	public void SetWorkerCount(int32 workerCount)
	{
		using (syncMonitor.Enter())
		{
			int32 resolved = ResolveWorkerCount(workerCount);
			if (!jobs.IsExternal && jobs.WorkerCount == resolved)
				return;

			// Deleting the pool joins its workers. The monitor guarantees no Step()
			// is in flight while it happens.
			delete jobs;
			jobs = new .(resolved);
			ResetSlices();
		}
	}

	// Runs the parallel stages on the host's scheduler instead of the built-in pool;
	// null returns to inline mode. The caller keeps ownership and must keep the
	// executor alive while installed. If Step() itself runs inside one of that
	// executor's jobs, the executor must support nested dispatch.
	public void SetJobExecutor(IJobExecutor executor)
	{
		using (syncMonitor.Enter())
		{
			delete jobs;
			jobs = (executor != null) ? new JobSystem(executor) : new JobSystem((int32)0);
			ResetSlices();
		}
	}

	private static int32 ResolveWorkerCount(int32 workerCount)
	{
		if (workerCount < 0)
			return JobSystem.ComputeAutomaticWorkerCount();
		return Math.Clamp(workerCount, 0, JobSystem.MaxWorkers);
	}

	private int ComputeMaxSlices()
	{
		if (jobs.WorkerCount == 0)
			return 1;
		return Math.Clamp(jobs.TotalThreadCount * SlicesPerWorker, 1, MaxManifoldSlices);
	}

	// Grows or shrinks the per-slice narrowphase buffers to the current pool size.
	// Only called outside Step() (construction and SetWorkerCount).
	private void ResetSlices()
	{
		int sliceCount = ComputeMaxSlices();
		while (workerManifolds.Count < sliceCount)
		{
			List<ContactManifold> slice = new .();
			slice.Reserve(SliceListReserve);
			workerManifolds.Add(slice);
		}
		while (workerManifolds.Count > sliceCount)
		{
			delete workerManifolds.Back;
			workerManifolds.PopBack();
		}
		sliceStarts.Reserve(sliceCount + 1);
	}

	public float Alpha
	{
		get
		{
			double stepTime;
			float stepDelta;
			using (syncMonitor.Enter())
			{
				stepTime = lastStepTime;
				stepDelta = stepDeltaTime;
			}

			double elapsed = stopwatch.Elapsed.TotalSeconds - stepTime;
			return Math.Clamp((float)(elapsed / stepDelta), 0.0f, 1.0f);
		}
	}

	// Number of completed Step() calls. Commands are applied before the physics of
	// the step whose number equals their targetTick, so a command queued for
	// TickCount takes effect at the start of the next Step().
	public uint64 TickCount
	{
		get
		{
			using (syncMonitor.Enter())
				return tickCount;
		}
	}

	public void SetWorldBounds(float widthMeters, float heightMeters)
	{
		using (syncMonitor.Enter())
		{
			if (!IsPositive(widthMeters) || !IsPositive(heightMeters))
			{
				Report(.InvalidSettings, "world bounds ignored: size must be positive and finite");
				return;
			}
			worldBounds = .(.(0.0f, 0.0f), .(widthMeters, heightMeters));
			useWorldBounds = true;
			worldBoundsMode = .Clamp;
		}
	}

	public bool IsBodyOutOfWorld(BodyId id)
	{
		using (syncMonitor.Enter())
		{
			int index;
			return storage.TryGetIndex(id, out index) && storage.flags[index].HasFlag(.OutOfWorld);
		}
	}

	public BodyId CreateBody(Vector2D startPos, float mass = 1.0f, bool isStatic = false, float gravityScale = 1.0f, bool freezeRotation = false, bool computeMassFromDensity = false)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckBodyInput(startPos, mass, gravityScale))
				return .Invalid;
			return storage.Create(startPos, mass, isStatic, gravityScale, freezeRotation, computeMassFromDensity);
		}
	}

	// A body with no colliders; attach them with AddCollider. Mass stays the
	// explicit value until colliders define a distribution.
	public BodyId CreateEmptyBody(Vector2D startPos, float mass = 1.0f, bool isStatic = false, float gravityScale = 1.0f, bool freezeRotation = false, bool computeMassFromDensity = false)
	{
		return CreateBody(startPos, mass, isStatic, gravityScale, freezeRotation, computeMassFromDensity);
	}

	public ShapeId AddCollider(BodyId id, ColliderDesc desc, Vector2D centre, ColliderSettings settings, float localAngle = 0.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, IsFinite(localAngle), centre, settings.density) || !CheckDesc(id, desc))
				return .Invalid;
			return CheckGeometry(storage.AddCollider(id, desc, centre, settings, localAngle), id);
		}
	}

	// Collider by stable per-body index (0 = first collider ever added). Invalid
	// when the index is vacant or out of range.
	public ShapeId GetColliderShape(BodyId id, int colliderIndex)
	{
		using (syncMonitor.Enter())
			return storage.GetColliderShape(id, colliderIndex);
	}

	// Preferred API: creates a body and returns a Rigidbody handle that exposes
	// engine-style properties while the actual state stays in the SoA storage.
	public Rigidbody AddBody(Vector2D startPos, float mass = 1.0f, bool isStatic = false, float gravityScale = 1.0f, bool freezeRotation = false, bool computeMassFromDensity = false)
	{
		return .(this, CreateBody(startPos, mass, isStatic, gravityScale, freezeRotation, computeMassFromDensity));
	}

	public void DestroyBody(BodyId id)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.DestroyBody(id));
	}

	public void DestroyBody(Rigidbody body)
	{
		if (body.world == this)
			DestroyBody(body.id);
	}

	// Provider-facing identity. Tokens are nonzero, never reused, unique across
	// worlds in this process, and persist through slot reuse and snapshot restore.
	// shortcut: token -> id lookup is a linear slot scan; add a map if it gets hot.
	public uint32 GetBodyToken(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsValid(id) ? storage.tokens[(int)id.index] : 0;
	}

	public bool TryGetBodyId(uint32 token, out BodyId id)
	{
		id = .Invalid;
		if (token == 0)
			return false;
		using (syncMonitor.Enter())
		{
			for (int i = 0; i < storage.tokens.Count; i++)
			{
				if (storage.active[i] && storage.tokens[i] == token)
				{
					id = .((uint32)i, storage.generations[i]);
					return true;
				}
			}
		}
		return false;
	}

	public uint32 GetColliderToken(ShapeId id)
	{
		using (syncMonitor.Enter())
		{
			int index = (int)id.index;
			if (!id.IsValid || index >= shapes.metas.Count || !shapes.metas[index].active || shapes.metas[index].generation != id.generation)
				return 0;
			return shapes.tokens[index];
		}
	}

	public bool TryGetColliderId(uint32 token, out ShapeId id)
	{
		id = .Invalid;
		if (token == 0)
			return false;
		using (syncMonitor.Enter())
		{
			for (int i = 0; i < shapes.tokens.Count; i++)
			{
				if (shapes.metas[i].active && shapes.tokens[i] == token)
				{
					id = .((uint32)i, shapes.metas[i].generation);
					return true;
				}
			}
		}
		return false;
	}

	public uint32 GetJointToken(JointId id)
	{
		using (syncMonitor.Enter())
			return joints.IsValid(id) ? joints.tokens[(int)id.index] : 0;
	}

	public bool TryGetJointId(uint32 token, out JointId id)
	{
		id = .Invalid;
		if (token == 0)
			return false;
		using (syncMonitor.Enter())
		{
			for (int i = 0; i < joints.tokens.Count; i++)
			{
				if (joints.metas[i].active && joints.tokens[i] == token)
				{
					id = .((uint32)i, joints.metas[i].generation);
					return true;
				}
			}
		}
		return false;
	}

	// Destroys a live body immediately and reports whether the handle was live.
	public bool TryDestroyBody(BodyId id)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return false;
			QueueLocal(PhysicsCommand.DestroyBody(id));
			return true;
		}
	}

	public bool TryDestroyJoint(JointId id)
	{
		using (syncMonitor.Enter())
		{
			if (!joints.IsValid(id))
				return false;
			QueueLocal(PhysicsCommand.DestroyJoint(id));
			return true;
		}
	}

	public bool TryGetBodyStatus(BodyId id, out BodyStatus2D status)
	{
		status = 0;
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return false;
			int i = (int)id.index;
			BodyFlags f = storage.flags[i];
			if (f.HasFlag(.IsSleeping))
				status |= .Sleeping;
			if (f.HasFlag(.Continuous))
				status |= .Continuous;
			if (f.HasFlag(.OutOfWorld))
				status |= .OutOfWorld;
			switch (storage.motions[i])
			{
			case .Dynamic: status |= .Dynamic;
			case .Kinematic: status |= .Kinematic;
			default: status |= .Static;
			}
			return true;
		}
	}

	public bool IsBodyValid(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsValid(id);
	}

	public void SetCircleShape(BodyId id, float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (CheckCollider(id, IsPositive(radius), offset, density))
				storage.SetCircleShape(id, CircleShape(radius, restitution, friction, offset), density);
		}
	}

	public void SetBoxShape(BodyId id, float width, float height, float restitution = 0.5f, float friction = 0.4f, Vector2D offset = .Zero, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (CheckCollider(id, IsPositive(width) && IsPositive(height), offset, density))
				storage.SetBoxShape(id, BoxShape(width, height, restitution, friction, offset), density);
		}
	}

	// Compound API: appends a shape to the body's intrusive shape list and
	// recalculates the body's mass, centroid and inertia.
	public ShapeId AddCircleShape(BodyId id, float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, IsPositive(radius), offset, density))
				return .Invalid;
			return storage.AddCircleShape(id, CircleShape(radius, restitution, friction, offset), filter, density);
		}
	}

	public ShapeId AddBoxShape(BodyId id, float width, float height, float restitution = 0.5f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, IsPositive(width) && IsPositive(height), offset, density))
				return .Invalid;
			return storage.AddBoxShape(id, BoxShape(width, height, restitution, friction, offset), filter, density);
		}
	}

	// Capsules are authored as a half-length along the body-local X axis plus a
	// radius and an offset; the storage shape keeps the two local endpoints.
	public ShapeId AddCapsuleShape(BodyId id, float halfLength, float radius, float restitution = 0.6f, float friction = 0.4f, Vector2D offset = .Zero, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, IsPositive(radius) && IsNonNegative(halfLength), offset, density))
				return .Invalid;
			return storage.AddCapsuleShape(id, CapsuleShape.FromCenterHalfLength(offset, halfLength, radius, restitution, friction), filter, density);
		}
	}

	public ShapeId AddPolygonShape(BodyId id, PolygonShape shape, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, true, .Zero, density))
				return .Invalid;
			return CheckGeometry(storage.AddPolygonShape(id, shape, filter, density), id);
		}
	}

	public ShapeId AddPolygonShape(BodyId id, Span<Vector2D> vertices, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, true, .Zero, density) || !CheckVertices(id, vertices))
				return .Invalid;
			return CheckGeometry(storage.AddPolygonShape(id, vertices, restitution, friction, filter, density), id);
		}
	}

	public ShapeId AddSegmentShape(BodyId id, Vector2D p1, Vector2D p2, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f, bool isTwoSided = false)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, true, .Zero, density) || !CheckVertices(id, Vector2D[2](p1, p2)))
				return .Invalid;
			return CheckGeometry(storage.AddSegmentShape(id, SegmentShape(p1, p2, restitution, friction, !isTwoSided), filter, density), id);
		}
	}

	public ShapeId AddChainShape(BodyId id, Span<Vector2D> vertices, bool loop = false, float restitution = 0.5f, float friction = 0.4f, CollisionFilter filter = CollisionFilter.Default, float density = 1.0f, bool isTwoSided = false)
	{
		using (syncMonitor.Enter())
		{
			if (!CheckCollider(id, true, .Zero, density) || !CheckVertices(id, vertices))
				return .Invalid;
			return CheckGeometry(storage.AddChainShape(id, vertices, loop, restitution, friction, filter, density, isTwoSided), id);
		}
	}

	public bool RemoveShape(ShapeId shapeId)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsShapeValid(shapeId))
				return CheckShapeSetting(false, shapeId);

			QueueLocal(PhysicsCommand.RemoveShape(shapeId));
			return true;
		}
	}

	public bool IsShapeValid(ShapeId shapeId)
	{
		using (syncMonitor.Enter())
			return storage.IsShapeValid(shapeId);
	}

	// Marks a shape as a sensor: it still participates in broadphase/narrowphase
	// and reports SensorEvents, but the solver ignores its manifolds, so sensor
	// zones never deflect anything.
	public bool SetShapeSensor(ShapeId shapeId, bool isSensor)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeSensor(shapeId, isSensor), shapeId);
	}

	public bool SetShapeFriction(ShapeId shapeId, float value)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeFriction(shapeId, value), shapeId);
	}

	public bool SetBodyFriction(BodyId id, float value)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodyFriction(id, value), id);
	}

	public bool SetShapeRestitution(ShapeId shapeId, float value)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeRestitution(shapeId, value), shapeId);
	}

	public bool SetBodyRestitution(BodyId id, float value)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodyRestitution(id, value), id);
	}

	public bool SetShapeCollisionFilter(ShapeId shapeId, CollisionFilter filter)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeCollisionFilter(shapeId, filter), shapeId);
	}

	public bool SetBodyCollisionFilter(BodyId id, CollisionFilter filter)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodyCollisionFilter(id, filter), id);
	}

	public bool SetShapeFrictionCombine(ShapeId shapeId, CombineRule rule)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeFrictionCombine(shapeId, rule), shapeId);
	}

	public bool SetBodyFrictionCombine(BodyId id, CombineRule rule)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodyFrictionCombine(id, rule), id);
	}

	public bool SetShapeRestitutionCombine(ShapeId shapeId, CombineRule rule)
	{
		using (syncMonitor.Enter())
			return CheckShapeSetting(storage.SetShapeRestitutionCombine(shapeId, rule), shapeId);
	}

	public bool SetBodyRestitutionCombine(BodyId id, CombineRule rule)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodyRestitutionCombine(id, rule), id);
	}

	public bool SetBodySensor(BodyId id, bool isSensor)
	{
		using (syncMonitor.Enter())
			return CheckBodySetting(storage.SetBodySensor(id, isSensor), id);
	}

	public bool IsShapeSensor(ShapeId shapeId)
	{
		using (syncMonitor.Enter())
			return storage.IsShapeSensor(shapeId);
	}

	// Per-shape mass density. Queued like the other mass mutations so lockstep
	// peers apply it on the same tick; the owning body's mass, center of mass and
	// inertia are recalculated when the command is applied.
	public bool SetShapeDensity(ShapeId shapeId, float density)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsShapeValid(shapeId))
				return CheckShapeSetting(false, shapeId);

			QueueLocal(PhysicsCommand.SetShapeDensity(shapeId, density));
			return true;
		}
	}

	public bool TryGetShapeDensity(ShapeId shapeId, out float density)
	{
		using (syncMonitor.Enter())
			return storage.TryGetShapeDensity(shapeId, out density);
	}

	public float GetShapeDensity(ShapeId shapeId)
	{
		float density;
		if (TryGetShapeDensity(shapeId, out density))
			return density;
		return 1.0f;
	}

	// Per-tick contact/sensor events, valid until the next Step(). The buffers are
	// reused, so callers must copy anything they keep.
	public int GetContactEventCount()
	{
		using (syncMonitor.Enter())
			return eventBuffer.contactEvents.Count;
	}

	public bool TryGetContactEvent(int index, out ContactEvent contactEvent)
	{
		using (syncMonitor.Enter())
		{
			if (index < 0 || index >= eventBuffer.contactEvents.Count)
			{
				contactEvent = .();
				return false;
			}

			contactEvent = eventBuffer.contactEvents[index];
			return true;
		}
	}

	public int GetSensorEventCount()
	{
		using (syncMonitor.Enter())
			return eventBuffer.sensorEvents.Count;
	}

	public bool TryGetSensorEvent(int index, out SensorEvent sensorEvent)
	{
		using (syncMonitor.Enter())
		{
			if (index < 0 || index >= eventBuffer.sensorEvents.Count)
			{
				sensorEvent = .();
				return false;
			}

			sensorEvent = eventBuffer.sensorEvents[index];
			return true;
		}
	}

	// -------------------------------------------------------------------------
	// Joints
	// -------------------------------------------------------------------------

	// Immediate creation (like shape topology) so the caller gets the JointId.
	// Deterministic/networked callers can instead reserve an id and enqueue a
	// CreateJoint command with it.
	public JointId AddDistanceJoint(DistanceJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateDistanceJoint(def));
	}

	// Distance joint between two world-space anchors. A negative length derives
	// the rest length from the anchors.
	public JointId AddDistanceJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchorA, Vector2D worldAnchorB, float length = -1.0f, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			DistanceJointDef def = DistanceJointDef.FromWorldAnchors(storage, bodyA, bodyB, worldAnchorA, worldAnchorB);
			if (length >= 0.0f)
				def.restLength = length;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateDistanceJoint(def));
		}
	}

	// Body-center to fixed world anchor. The body is free to rotate around the
	// anchor; the length is held.
	public JointId AddDistanceJoint(BodyId bodyA, Vector2D worldAnchor, float length = -1.0f, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			DistanceJointDef def = DistanceJointDef.Default();
			def.bodyA = bodyA;
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
			def.collideConnected = collideConnected;
			int indexA;
			if (length >= 0.0f)
				def.restLength = length;
			else if (storage.TryGetIndex(bodyA, out indexA))
				def.restLength = (worldAnchor - storage.positions[indexA]).Length;
			else
				def.restLength = 0.0f;
			return Checked(joints.CreateDistanceJoint(def));
		}
	}

	// Soft spring from the body center to a fixed world anchor.
	public JointId AddSpringJoint(BodyId bodyA, Vector2D worldAnchor, float restLength, float frequency, float dampingRatio, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			DistanceJointDef def = DistanceJointDef.Default();
			def.bodyA = bodyA;
			def.bodyB = BodyId.Invalid;
			def.worldAnchorB = worldAnchor;
			def.restLength = restLength;
			def.useSpring = true;
			def.frequency = frequency;
			def.dampingRatio = dampingRatio;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateDistanceJoint(def));
		}
	}

	// Soft spring between two world-space anchors.
	public JointId AddSpringJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchorA, Vector2D worldAnchorB, float restLength, float frequency, float dampingRatio, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			DistanceJointDef def = DistanceJointDef.FromWorldAnchors(storage, bodyA, bodyB, worldAnchorA, worldAnchorB);
			def.restLength = restLength;
			def.useSpring = true;
			def.frequency = frequency;
			def.dampingRatio = dampingRatio;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateDistanceJoint(def));
		}
	}

	// Revolute (hinge/pin) joint from a fully authored definition.
	public JointId AddRevoluteJoint(RevoluteJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateRevoluteJoint(def));
	}

	// Revolute joint whose two body-local anchors share one world anchor.
	public JointId AddRevoluteJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			RevoluteJointDef def = RevoluteJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor);
			def.collideConnected = collideConnected;
			return Checked(joints.CreateRevoluteJoint(def));
		}
	}

	// Revolute hinge pinned to a fixed world point.
	public JointId AddRevoluteJoint(BodyId bodyA, Vector2D worldAnchor, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			RevoluteJointDef def = RevoluteJointDef.FromWorldAnchor(storage, bodyA, BodyId.Invalid, worldAnchor);
			def.collideConnected = collideConnected;
			return Checked(joints.CreateRevoluteJoint(def));
		}
	}

	// Prismatic (slider) joint from a fully authored definition.
	public JointId AddPrismaticJoint(PrismaticJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreatePrismaticJoint(def));
	}

	// Slider whose two body-local anchors share one world anchor and whose axis
	// is given in world space; the axis is converted into body A's local frame.
	public JointId AddPrismaticJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, Vector2D worldAxis, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			PrismaticJointDef def = PrismaticJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor, worldAxis);
			def.collideConnected = collideConnected;
			return Checked(joints.CreatePrismaticJoint(def));
		}
	}

	// Slider pinned to a fixed world anchor.
	public JointId AddPrismaticJoint(BodyId bodyA, Vector2D worldAnchor, Vector2D worldAxis)
	{
		using (syncMonitor.Enter())
		{
			PrismaticJointDef def = PrismaticJointDef.FromWorldAnchor(storage, bodyA, BodyId.Invalid, worldAnchor, worldAxis);
			return Checked(joints.CreatePrismaticJoint(def));
		}
	}

	// Wheel joint from a fully authored definition.
	public JointId AddWheelJoint(WheelJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateWheelJoint(def));
	}

	// Wheel joint whose anchors share one world anchor and whose suspension axis
	// is given in world space.
	public JointId AddWheelJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, Vector2D worldAxis, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			WheelJointDef def = WheelJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor, worldAxis);
			def.collideConnected = collideConnected;
			return Checked(joints.CreateWheelJoint(def));
		}
	}

	// Wheel joint between body A and a fixed world anchor.
	public JointId AddWheelJoint(BodyId bodyA, Vector2D worldAnchor, Vector2D worldAxis)
	{
		using (syncMonitor.Enter())
		{
			WheelJointDef def = WheelJointDef.FromWorldAnchor(storage, bodyA, BodyId.Invalid, worldAnchor, worldAxis);
			return Checked(joints.CreateWheelJoint(def));
		}
	}

	// Weld (fixed) joint from a fully authored definition.
	public JointId AddWeldJoint(WeldJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateWeldJoint(def));
	}

	// Weld whose two body-local anchors share one world anchor.
	public JointId AddWeldJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			WeldJointDef def = WeldJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor);
			def.collideConnected = collideConnected;
			return Checked(joints.CreateWeldJoint(def));
		}
	}

	// Weld pinning the body rigidly to a fixed world point.
	public JointId AddWeldJoint(BodyId bodyA, Vector2D worldAnchor)
	{
		using (syncMonitor.Enter())
		{
			WeldJointDef def = WeldJointDef.FromWorldAnchor(storage, bodyA, BodyId.Invalid, worldAnchor);
			return Checked(joints.CreateWeldJoint(def));
		}
	}

	// Friction (relative velocity damper) joint from a fully authored definition.
	public JointId AddFrictionJoint(FrictionJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateFrictionJoint(def));
	}

	// Friction joint whose body-local anchors share one world anchor. maxForce and
	// maxTorque are the per-axis impulse caps in Newtons and Newton-metres.
	public JointId AddFrictionJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor, float maxForce, float maxTorque, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			FrictionJointDef def = FrictionJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor);
			def.maxForce = maxForce;
			def.maxTorque = maxTorque;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateFrictionJoint(def));
		}
	}

	// Friction joint between body A and a fixed world point.
	public JointId AddFrictionJoint(BodyId bodyA, Vector2D worldAnchor, float maxForce, float maxTorque)
	{
		using (syncMonitor.Enter())
		{
			FrictionJointDef def = FrictionJointDef.FromWorldAnchor(storage, bodyA, BodyId.Invalid, worldAnchor);
			def.maxForce = maxForce;
			def.maxTorque = maxTorque;
			return Checked(joints.CreateFrictionJoint(def));
		}
	}

	// Box2D-style Motor joint from a fully authored definition.
	public JointId AddMotorJoint(MotorJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateMotorJoint(def));
	}

	// Motor joint driving body B toward body A's origin plus linearOffset (body A
	// local frame) and the relative angle toward angularOffset.
	public JointId AddMotorJoint(BodyId bodyA, BodyId bodyB, Vector2D linearOffset, float angularOffset, float maxForce = 1.0f, float maxTorque = 1.0f, float correctionFactor = 0.3f)
	{
		using (syncMonitor.Enter())
		{
			MotorJointDef def = MotorJointDef.Default();
			def.bodyA = bodyA;
			def.bodyB = bodyB;
			def.linearOffset = linearOffset;
			def.angularOffset = angularOffset;
			def.maxForce = maxForce;
			def.maxTorque = maxTorque;
			def.correctionFactor = correctionFactor;
			return Checked(joints.CreateMotorJoint(def));
		}
	}

	// Mouse (drag) joint from a fully authored definition.
	public JointId AddMouseJoint(MouseJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateMouseJoint(def));
	}

	// Pulley joint from a fully authored definition.
	public JointId AddPulleyJoint(PulleyJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreatePulleyJoint(def));
	}

	// Pulley joint between two world-space body anchors, each pulled toward its
	// own fixed ground anchor. ratio > 1 gives body B the mechanical advantage.
	public JointId AddPulleyJoint(BodyId bodyA, BodyId bodyB, Vector2D groundAnchorA, Vector2D groundAnchorB,
		Vector2D worldAnchorA, Vector2D worldAnchorB, float ratio = 1.0f, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			PulleyJointDef def = PulleyJointDef.FromWorldAnchors(storage, bodyA, bodyB,
				groundAnchorA, groundAnchorB, worldAnchorA, worldAnchorB, ratio);
			def.collideConnected = collideConnected;
			return Checked(joints.CreatePulleyJoint(def));
		}
	}

	// Gear joint from a fully authored definition. The referenced joints must
	// already exist and be Revolute or Prismatic joints.
	public JointId AddGearJoint(GearJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateGearJoint(def));
	}

	// Gear joint coupling two existing revolute/prismatic joints by ratio.
	public JointId AddGearJoint(JointId jointA, JointId jointB, float ratio = 1.0f, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			GearJointDef def = GearJointDef.Default();
			def.jointA = jointA;
			def.jointB = jointB;
			def.ratio = ratio;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateGearJoint(def));
		}
	}

	// Groove joint from a fully authored definition.
	public JointId AddGrooveJoint(GrooveJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateGrooveJoint(def));
	}

	// Groove joint whose segment and body anchor are given in world space. Body B's
	// anchor is free to slide along the segment but cannot leave it.
	public JointId AddGrooveJoint(BodyId bodyA, BodyId bodyB, Vector2D worldGrooveA, Vector2D worldGrooveB,
		Vector2D worldAnchorB, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			GrooveJointDef def = GrooveJointDef.FromWorldAnchors(storage, bodyA, bodyB, worldGrooveA, worldGrooveB, worldAnchorB);
			def.collideConnected = collideConnected;
			return Checked(joints.CreateGrooveJoint(def));
		}
	}

	// Ratchet joint from a fully authored definition.
	public JointId AddRatchetJoint(RatchetJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateRatchetJoint(def));
	}

	// One-way angular ratchet between two bodies. The reference angle is captured
	// at creation, so the current relative angle starts at the origin of the tooth
	// pattern offset by phase.
	public JointId AddRatchetJoint(BodyId bodyA, BodyId bodyB, float pitch, float phase = 0.0f, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			RatchetJointDef def = RatchetJointDef.Default();
			def.bodyA = bodyA;
			def.bodyB = bodyB;
			def.pitch = pitch;
			def.phase = phase;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateRatchetJoint(def));
		}
	}

	// One-way ratchet between body A and the fixed world orientation.
	public JointId AddRatchetJoint(BodyId bodyA, float pitch, float phase = 0.0f)
	{
		using (syncMonitor.Enter())
		{
			RatchetJointDef def = RatchetJointDef.Default();
			def.bodyA = bodyA;
			def.pitch = pitch;
			def.phase = phase;
			return Checked(joints.CreateRatchetJoint(def));
		}
	}

	// Generic configurable joint from a fully authored definition.
	public JointId AddGenericJoint(GenericJointDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateGenericJoint(def));
	}

	// Generic joint whose local anchors are derived from a shared world anchor and
	// whose three degrees of freedom are configured by the caller.
	public JointId AddGenericJoint(BodyId bodyA, BodyId bodyB, Vector2D worldAnchor,
		GenericAxis linearX, GenericAxis linearY, GenericAxis angular, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			GenericJointDef def = GenericJointDef.FromWorldAnchor(storage, bodyA, bodyB, worldAnchor);
			def.linearX = linearX;
			def.linearY = linearY;
			def.angular = angular;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateGenericJoint(def));
		}
	}

	// Drag joint pulling the body center towards a world target.
	public JointId AddMouseJoint(BodyId body, Vector2D target, float maxForce = 1000.0f, float frequency = 5.0f, float dampingRatio = 0.7f)
	{
		using (syncMonitor.Enter())
		{
			MouseJointDef def = MouseJointDef.Default();
			def.body = body;
			def.target = target;
			def.maxForce = maxForce;
			def.frequency = frequency;
			def.dampingRatio = dampingRatio;
			return Checked(joints.CreateMouseJoint(def));
		}
	}

	// DampedRotarySpring from a fully authored definition.
	public JointId AddDampedRotarySpring(DampedRotarySpringDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromDampedRotarySpring(def)));
	}

	// Angular spring between two bodies, measured from their current relative
	// angle. restAngle is the target relative displacement.
	public JointId AddDampedRotarySpring(BodyId bodyA, BodyId bodyB, float restAngle, float frequency, float dampingRatio, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			DampedRotarySpringDef def = DampedRotarySpringDef.Default();
			def.bodyA = bodyA;
			def.bodyB = bodyB;
			def.restAngle = restAngle;
			def.frequency = frequency;
			def.dampingRatio = dampingRatio;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromDampedRotarySpring(def)));
		}
	}

	// Angular spring between body A and the fixed world orientation.
	public JointId AddDampedRotarySpring(BodyId bodyA, float restAngle, float frequency, float dampingRatio)
	{
		using (syncMonitor.Enter())
		{
			DampedRotarySpringDef def = DampedRotarySpringDef.Default();
			def.bodyA = bodyA;
			def.bodyB = BodyId.Invalid;
			def.restAngle = restAngle;
			def.frequency = frequency;
			def.dampingRatio = dampingRatio;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromDampedRotarySpring(def)));
		}
	}

	// RotaryLimit from a fully authored definition.
	public JointId AddRotaryLimit(RotaryLimitDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromRotaryLimit(def)));
	}

	// Angle-range limit between two bodies (no positional anchoring).
	public JointId AddRotaryLimit(BodyId bodyA, BodyId bodyB, float lowerAngle, float upperAngle, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			RotaryLimitDef def = RotaryLimitDef.Default();
			def.bodyA = bodyA;
			def.bodyB = bodyB;
			def.lowerAngle = lowerAngle;
			def.upperAngle = upperAngle;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromRotaryLimit(def)));
		}
	}

	// Angle-range limit between body A and the fixed world orientation.
	public JointId AddRotaryLimit(BodyId bodyA, float lowerAngle, float upperAngle)
	{
		using (syncMonitor.Enter())
		{
			RotaryLimitDef def = RotaryLimitDef.Default();
			def.bodyA = bodyA;
			def.bodyB = BodyId.Invalid;
			def.lowerAngle = lowerAngle;
			def.upperAngle = upperAngle;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromRotaryLimit(def)));
		}
	}

	// SimpleMotor from a fully authored definition.
	public JointId AddSimpleMotor(SimpleMotorDef def)
	{
		using (syncMonitor.Enter())
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromSimpleMotor(def)));
	}

	// Constant relative angular velocity between two bodies.
	public JointId AddSimpleMotor(BodyId bodyA, BodyId bodyB, float motorSpeed, float maxMotorTorque, bool collideConnected = false)
	{
		using (syncMonitor.Enter())
		{
			SimpleMotorDef def = SimpleMotorDef.Default();
			def.bodyA = bodyA;
			def.bodyB = bodyB;
			def.motorSpeed = motorSpeed;
			def.maxMotorTorque = maxMotorTorque;
			def.collideConnected = collideConnected;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromSimpleMotor(def)));
		}
	}

	// Constant angular velocity of body A relative to the fixed world.
	public JointId AddSimpleMotor(BodyId bodyA, float motorSpeed, float maxMotorTorque)
	{
		using (syncMonitor.Enter())
		{
			SimpleMotorDef def = SimpleMotorDef.Default();
			def.bodyA = bodyA;
			def.bodyB = BodyId.Invalid;
			def.motorSpeed = motorSpeed;
			def.maxMotorTorque = maxMotorTorque;
			return Checked(joints.CreateAuxJoint(AuxJointDef.FromSimpleMotor(def)));
		}
	}

	// Queued mouse-target update; wakes the dragged body.
	public void SetJointTarget(JointId id, Vector2D target)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointTarget(id, target));
	}

	// Pre-assigns a joint slot for a queued CreateJoint command. The handle is
	// deterministic and remains invalid until the command is applied.
	public JointId ReserveJointSlot()
	{
		using (syncMonitor.Enter())
			return joints.ReserveSlot();
	}

	public void DestroyJoint(JointId id)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.DestroyJoint(id));
	}

	public void SetJointEnabled(JointId id, bool enabled)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointEnabled(id, enabled));
	}

	public void SetJointBreakThresholds(JointId id, float force, float torque)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointBreakThresholds(id, force, torque));
	}

	public void SetJointMotor(JointId id, bool enabled, float speed, float maxMagnitude)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointMotor(id, enabled, speed, maxMagnitude));
	}

	public void SetJointLimits(JointId id, bool enabled, float lower, float upper)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointLimits(id, enabled, lower, upper));
	}

	// Queued wheel-suspension tune; frequency 0 makes the suspension rigid.
	public void SetJointSuspension(JointId id, float frequency, float dampingRatio)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointSuspension(id, frequency, dampingRatio));
	}

	// Queued soft-weld tune; stiffness 0 restores a rigid weld.
	public void SetJointWeldSoftness(JointId id, float stiffness, float damping)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointWeldSoftness(id, stiffness, damping));
	}

	// Queued friction impulse caps.
	public void SetJointFrictionLimits(JointId id, float maxForce, float maxTorque)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointFrictionLimits(id, maxForce, maxTorque));
	}

	// Queued motor pose target (linearOffset in body A's local frame).
	public void SetMotorJointTarget(JointId id, Vector2D linearOffset, float angularOffset, float correctionFactor = 0.3f)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointMotorTarget(id, linearOffset, angularOffset, correctionFactor));
	}

	// Queued motor force/torque caps.
	public void SetMotorJointLimits(JointId id, float maxForce, float maxTorque)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetJointMotorLimits(id, maxForce, maxTorque));
	}

	public void WakeJoint(JointId id)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.WakeJoint(id));
	}

	public bool IsJointValid(JointId id)
	{
		using (syncMonitor.Enter())
			return joints.IsValid(id);
	}

	public int GetJointCount()
	{
		using (syncMonitor.Enter())
			return joints.GetActiveJointCount();
	}

	public int GetJointSlotCount()
	{
		using (syncMonitor.Enter())
			return joints.SlotCount;
	}

	public JointId GetJointIdAtSlot(int slot)
	{
		using (syncMonitor.Enter())
		{
			if (slot < 0 || slot >= joints.metas.Count || !joints.metas[slot].active)
				return JointId.Invalid;
			return .((uint32)slot, joints.metas[slot].generation);
		}
	}

	public bool TryGetJointBodies(JointId id, out BodyId bodyA, out BodyId bodyB)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
			{
				bodyA = BodyId.Invalid;
				bodyB = BodyId.Invalid;
				return false;
			}

			bodyA = joints.metas[index].bodyA;
			bodyB = joints.metas[index].bodyB;
			return true;
		}
	}

	// Copy of a joint's runtime metadata (type, flags, bodies, break thresholds,
	// last reaction). Used by debug rendering and diagnostics.
	public bool TryGetJointMeta(JointId id, out JointMeta meta)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
			{
				meta = .();
				return false;
			}

			meta = joints.metas[index];
			return true;
		}
	}

	public bool TryGetJointReaction(JointId id, out float force, out float torque)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
			{
				force = 0.0f;
				torque = 0.0f;
				return false;
			}

			force = joints.metas[index].reactionForce;
			torque = joints.metas[index].reactionTorque;
			return true;
		}
	}

	public bool TryGetRevoluteJoint(JointId id, out RevoluteJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetRevoluteJoint(id, out joint);
	}

	public bool TryGetPrismaticJoint(JointId id, out PrismaticJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetPrismaticJoint(id, out joint);
	}

	public bool TryGetWheelJoint(JointId id, out WheelJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetWheelJoint(id, out joint);
	}

	public bool TryGetWeldJoint(JointId id, out WeldJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetWeldJoint(id, out joint);
	}

	public bool TryGetFrictionJoint(JointId id, out FrictionJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetFrictionJoint(id, out joint);
	}

	public bool TryGetMotorJoint(JointId id, out MotorJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetMotorJoint(id, out joint);
	}

	public bool TryGetMouseJoint(JointId id, out MouseJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetMouseJoint(id, out joint);
	}

	public bool TryGetAuxJoint(JointId id, out AuxJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetAuxJoint(id, out joint);
	}

	public bool TryGetPulleyJoint(JointId id, out PulleyJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetPulleyJoint(id, out joint);
	}

	public bool TryGetGearJoint(JointId id, out GearJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetGearJoint(id, out joint);
	}

	public bool TryGetGrooveJoint(JointId id, out GrooveJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetGrooveJoint(id, out joint);
	}

	public bool TryGetRatchetJoint(JointId id, out RatchetJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetRatchetJoint(id, out joint);
	}

	public bool TryGetGenericJoint(JointId id, out GenericJoint joint)
	{
		using (syncMonitor.Enter())
			return joints.TryGetGenericJoint(id, out joint);
	}

	// Relative joint angle of a revolute joint. World-anchored hinges report the
	// body rotation relative to the captured reference angle.
	public bool GetJointAngle(JointId id, out float angle)
	{
		angle = 0.0f;
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return false;
			JointMeta meta = joints.metas[index];

			float referenceAngle;
			if (meta.type == .Revolute && meta.poolIndex >= 0 && meta.poolIndex < joints.revoluteJoints.Count)
				referenceAngle = joints.revoluteJoints[meta.poolIndex].referenceAngle;
			else if (meta.type == .Weld && meta.poolIndex >= 0 && meta.poolIndex < joints.weldJoints.Count)
				referenceAngle = joints.weldJoints[meta.poolIndex].referenceAngle;
			else if ((meta.type == .DampedRotarySpring || meta.type == .RotaryLimit || meta.type == .SimpleMotor)
				&& meta.poolIndex >= 0 && meta.poolIndex < joints.auxJoints.Count)
				referenceAngle = joints.auxJoints[meta.poolIndex].referenceAngle;
			else
				return false;

			int indexA;
			if (!storage.TryGetIndex(meta.bodyA, out indexA))
				return false;

			int indexB;
			if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out indexB))
				angle = storage.rotations[indexB] - storage.rotations[indexA] - referenceAngle;
			else
				angle = storage.rotations[indexA] - referenceAngle;
			return true;
		}
	}

	// Joint translation along the slider/suspension axis (metres). A prismatic
	// joint reports its slider position; a wheel joint reports its suspension
	// compression (rest = 0).
	public bool GetJointTranslation(JointId id, out float translation)
	{
		translation = 0.0f;
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return false;

			int indexA;
			int indexB;
			Vector2D worldA;
			Vector2D worldB;
			Vector2D axis;
			if (!TryGetJointSliderFrame(joints.metas[index], out indexA, out indexB, out worldA, out worldB, out axis))
				return false;

			translation = Vector2D.Dot(axis, worldB - worldA);
			return true;
		}
	}

	// Relative speed of a joint. Angular joints (Revolute and the angular-only
	// auxiliary types) report radians/second; Prismatic and Wheel joints report
	// the linear speed along their axis (metres/second).
	public bool GetJointSpeed(JointId id, out float speed)
	{
		speed = 0.0f;
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return false;
			JointMeta meta = joints.metas[index];

			if (meta.type == .Prismatic || meta.type == .Wheel)
			{
				int indexA;
				int indexB;
				Vector2D worldA;
				Vector2D worldB;
				Vector2D axis;
				if (!TryGetJointSliderFrame(meta, out indexA, out indexB, out worldA, out worldB, out axis))
					return false;

				Vector2D rA = worldA - storage.Com(indexA);
				Vector2D d = worldB - worldA;
				float a1 = Vector2D.Cross(d + rA, axis);
				float a2 = 0.0f;
				float relative = -Vector2D.Dot(axis, storage.velocities[indexA]) - a1 * storage.angularVelocities[indexA];
				if (indexB >= 0)
				{
					Vector2D rB = worldB - storage.Com(indexB);
					a2 = Vector2D.Cross(rB, axis);
					relative += Vector2D.Dot(axis, storage.velocities[indexB]) + a2 * storage.angularVelocities[indexB];
				}
				speed = relative;
				return true;
			}

			if (meta.type != .Revolute
				&& meta.type != .DampedRotarySpring
				&& meta.type != .RotaryLimit
				&& meta.type != .SimpleMotor
				&& meta.type != .Weld
				&& meta.type != .Friction
				&& meta.type != .Motor)
				return false;

			int bodyIndexA;
			if (!storage.TryGetIndex(meta.bodyA, out bodyIndexA))
				return false;

			int bodyIndexB;
			if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out bodyIndexB))
				speed = storage.angularVelocities[bodyIndexB] - storage.angularVelocities[bodyIndexA];
			else
				speed = storage.angularVelocities[bodyIndexA];
			return true;
		}
	}

	// World-space anchors and body-A-local axis of a Prismatic or Wheel joint.
	// Used by GetJointTranslation/GetJointSpeed and the debug drawing helpers.
	private bool TryGetJointSliderFrame(JointMeta meta, out int indexA, out int indexB, out Vector2D worldA, out Vector2D worldB, out Vector2D axis)
	{
		indexA = -1;
		indexB = -1;
		worldA = .Zero;
		worldB = .Zero;
		axis = .Zero;

		Vector2D localAnchorA;
		Vector2D localAnchorB;
		Vector2D worldAnchorB;
		Vector2D localAxisA;
		if (meta.type == .Prismatic && meta.poolIndex >= 0 && meta.poolIndex < joints.prismaticJoints.Count)
		{
			PrismaticJoint joint = joints.prismaticJoints[meta.poolIndex];
			localAnchorA = joint.localAnchorA;
			localAnchorB = joint.localAnchorB;
			worldAnchorB = joint.worldAnchorB;
			localAxisA = joint.localAxisA;
		}
		else if (meta.type == .Wheel && meta.poolIndex >= 0 && meta.poolIndex < joints.wheelJoints.Count)
		{
			WheelJoint joint = joints.wheelJoints[meta.poolIndex];
			localAnchorA = joint.localAnchorA;
			localAnchorB = joint.localAnchorB;
			worldAnchorB = joint.worldAnchorB;
			localAxisA = joint.localAxisA;
		}
		else
			return false;

		if (!storage.TryGetIndex(meta.bodyA, out indexA))
			return false;

		float rotationA = storage.rotations[indexA];
		worldA = storage.positions[indexA] + localAnchorA.Rotate(rotationA);
		if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out indexB))
			worldB = storage.positions[indexB] + localAnchorB.Rotate(storage.rotations[indexB]);
		else
			worldB = worldAnchorB;

		axis = localAxisA.Rotate(rotationA);
		return true;
	}

	// Current world-space anchors of a joint (for debug drawing/tests).
	public bool TryGetJointWorldAnchors(JointId id, out Vector2D anchorA, out Vector2D anchorB)
	{
		anchorA = .Zero;
		anchorB = .Zero;

		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return false;

			JointMeta meta = joints.metas[index];
			if (meta.poolIndex < 0)
				return false;

			Vector2D localAnchorA;
			Vector2D localAnchorB;
			Vector2D worldAnchorB;
			if (meta.type == .Distance && meta.poolIndex < joints.distanceJoints.Count)
			{
				DistanceJoint joint = joints.distanceJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Revolute && meta.poolIndex < joints.revoluteJoints.Count)
			{
				RevoluteJoint joint = joints.revoluteJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Prismatic && meta.poolIndex < joints.prismaticJoints.Count)
			{
				PrismaticJoint joint = joints.prismaticJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Wheel && meta.poolIndex < joints.wheelJoints.Count)
			{
				WheelJoint joint = joints.wheelJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Weld && meta.poolIndex < joints.weldJoints.Count)
			{
				WeldJoint joint = joints.weldJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Friction && meta.poolIndex < joints.frictionJoints.Count)
			{
				FrictionJoint joint = joints.frictionJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Motor && meta.poolIndex < joints.motorJoints.Count)
			{
				// The Motor joint constrains the two body origins, so its debug
				// anchors are the origin points themselves.
				localAnchorA = .Zero;
				localAnchorB = .Zero;
				worldAnchorB = .Zero;
			}
			else if (meta.type == .Mouse && meta.poolIndex < joints.mouseJoints.Count)
			{
				MouseJoint joint = joints.mouseJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = .Zero;
				worldAnchorB = joint.target;
			}
			else if (meta.type == .Pulley && meta.poolIndex < joints.pulleyJoints.Count)
			{
				// The pulley's two body anchors; the fixed ground anchors are
				// available through TryGetPulleyJoint().
				PulleyJoint joint = joints.pulleyJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = .Zero;
			}
			else if (meta.type == .Groove && meta.poolIndex < joints.grooveJoints.Count)
			{
				// The groove start is body A's anchor; the end is available through
				// TryGetGrooveJoint().
				GrooveJoint joint = joints.grooveJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else if (meta.type == .Generic && meta.poolIndex < joints.genericJoints.Count)
			{
				GenericJoint joint = joints.genericJoints[meta.poolIndex];
				localAnchorA = joint.localAnchorA;
				localAnchorB = joint.localAnchorB;
				worldAnchorB = joint.worldAnchorB;
			}
			else
				return false;

			int bodyIndexA;
			int bodyIndexB = -1;
			if (!storage.TryGetIndex(meta.bodyA, out bodyIndexA))
				return false;

			anchorA = storage.positions[bodyIndexA] + localAnchorA.Rotate(storage.rotations[bodyIndexA]);
			if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out bodyIndexB))
				anchorB = storage.positions[bodyIndexB] + localAnchorB.Rotate(storage.rotations[bodyIndexB]);
			else
				anchorB = worldAnchorB;
			return true;
		}
	}

	public bool TryGetJointLength(JointId id, out float length)
	{
		Vector2D anchorA;
		Vector2D anchorB;
		if (!TryGetJointWorldAnchors(id, out anchorA, out anchorB))
		{
			length = 0.0f;
			return false;
		}

		length = (anchorB - anchorA).Length;
		return true;
	}

	public int GetJointBreakEventCount()
	{
		using (syncMonitor.Enter())
			return jointEvents.breakEvents.Count;
	}

	// Cumulative number of joints broken since the world was created. Diagnostic
	// only (never part of the state hash); drives the HUD and the break flash.
	public int GetTotalJointBreakCount()
	{
		using (syncMonitor.Enter())
			return totalJointBreakCount;
	}

	public bool TryGetJointBreakEvent(int index, out JointBreakEvent breakEvent)
	{
		using (syncMonitor.Enter())
		{
			if (index < 0 || index >= jointEvents.breakEvents.Count)
			{
				breakEvent = .();
				return false;
			}

			breakEvent = jointEvents.breakEvents[index];
			return true;
		}
	}

	// Diagnostics for the zero-allocation check: the summed capacity of every
	// reusable per-tick buffer. Once a scene reaches steady state this value must
	// not change across Step() calls.
	public int GetReusableBufferCapacity()
	{
		using (syncMonitor.Enter())
		{
			int total = 0;
			total += commands.GetBufferCapacity();
			total += treeBroadphase.GetBufferCapacity();
			total += stepManifolds.Capacity;
			total += solver.GetBufferCapacity() + ccdSolver.GetBufferCapacity();
			total += ccdBodies.Capacity + ccdCandidates.Capacity + ccdTileCandidates.Capacity + (ccdWitnesses?.Count ?? 0);
			total += eventBuffer.GetBufferCapacity();
			total += pairStates.Capacity + nextPairStates.Capacity + observedPairs.Capacity + sweptSensors.Capacity;
			total += warmStartImpulses.Capacity;
			total += snapshotBuffer.Capacity + stateBuffer.Capacity;
			total += constraintGraph.GetBufferCapacity();
			total += joints.GetBufferCapacity();
			total += jointSolver.GetBufferCapacity();
			total += jointEvents.GetBufferCapacity();
			total += coloringItems.Capacity;
			total += staticNeighbors.Capacity;
			total += sliceStarts.Capacity;
			total += colorBlockStarts.Capacity;
			for (int i = 0; i < workerManifolds.Count; i++)
				total += workerManifolds[i].Capacity;
			return total;
		}
	}

	public int GetManifoldCacheCount()
	{
		using (syncMonitor.Enter())
			return manifoldCache.Count;
	}

	public int GetSolverConstraintCount()
	{
		using (syncMonitor.Enter())
			return solver.ConstraintCount;
	}

	// Total scalar constraint rows solved last tick: each contact point contributes
	// a normal and a friction row, plus every active joint row (limit, motor,
	// spring and point rows included).
	public int GetConstraintRowCount()
	{
		using (syncMonitor.Enter())
			return solver.ConstraintCount * 2 + jointSolver.RowCount;
	}

	// How many contact constraints of the last Step() found their cached impulse.
	// Equals GetSolverConstraintCount() once a scene's contacts are steady.
	public int GetWarmStartedConstraintCount()
	{
		using (syncMonitor.Enter())
			return solver.warmStartedCount;
	}

	// Number of color batches in the last Step()'s constraint graph.
	public int GetConstraintColorCount()
	{
		using (syncMonitor.Enter())
			return constraintGraph.ColorCount;
	}

	// Verifies the last Step()'s coloring invariant: every solid manifold appears
	// exactly once and no mutable body appears twice within one color batch. Used
	// by the multi-thread parity suite.
	public bool ValidateConstraintColoring()
	{
		using (syncMonitor.Enter())
			return constraintGraph.Validate(storage, coloringItems);
	}

	public int GetShapeCount(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.GetShapeCount(id);
	}

	public void SetRotation(BodyId id, float rotationRadians)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetRotation(id, rotationRadians));
	}

	public void SetPosition(BodyId id, Vector2D position)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetPosition(id, position));
	}

	// Teleport: both parts of the pose at once, nothing swept or interpolated.
	// Drops the body's cached contact and joint impulses and wakes what was around
	// it. carryConnected moves the jointed dynamic bodies along (TeleportCarrying).
	public void SetPose(BodyId id, Vector2D position, float rotation, bool carryConnected = false)
	{
		using (syncMonitor.Enter())
		{
			PhysicsCommand command = PhysicsCommand.SetPose(id, position, rotation);
			command.boolValue = carryConnected;
			QueueLocal(command);
		}
	}

	public void SetVelocity(BodyId id, Vector2D velocity)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetVelocity(id, velocity));
	}

	public void SetAngularVelocity(BodyId id, float angularVelocity)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetAngularVelocity(id, angularVelocity));
	}

	// Explicit mass assignment; also switches the body out of Density mode.
	public void SetMass(BodyId id, float mass)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetMass(id, mass));
	}

	// Explicit mass, centre of mass and inertia; stays authoritative until
	// SetMassFromDensity.
	public void SetMassProperties(BodyId id, float mass, Vector2D centreOfMass, float inertia)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetMassProperties(id, mass, centreOfMass, inertia));
	}

	public void SetCentreOfMass(BodyId id, Vector2D centreOfMass)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetCentreOfMass, id, 0.0f, 0.0f, centreOfMass));
	}

	public void SetAdditionalMass(BodyId id, float additionalMass)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetAdditionalMass, id, additionalMass));
	}

	// 0 disables a cap (default).
	public void SetSpeedLimits(BodyId id, float maxLinearSpeed, float maxAngularSpeed)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetSpeedLimits, id, maxLinearSpeed, maxAngularSpeed));
	}

	public void SetPositionLocks(BodyId id, bool lockX, bool lockY)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetPositionLocks, id, lockX ? 1.0f : 0.0f, lockY ? 1.0f : 0.0f));
	}

	public bool TryGetBodyExtras(BodyId id, out BodyExtras value)
	{
		using (syncMonitor.Enter())
			return storage.TryGetExtras(id, out value);
	}

	public bool TryGetVelocityAtPoint(BodyId id, Vector2D worldPoint, out Vector2D velocity)
	{
		using (syncMonitor.Enter())
			return storage.TryGetVelocityAtPoint(id, worldPoint, out velocity);
	}

	// Switches the body to Density mode: total mass = sum(shape area * density).
	public void SetMassFromDensity(BodyId id)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetMassFromDensity(id));
	}

	public void SetGravityScale(BodyId id, float gravityScale)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetGravityScale(id, gravityScale));
	}

	public void SetStatic(BodyId id, bool isStatic)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetStatic(id, isStatic));
	}

	public void SetMotion(BodyId id, BodyMotion motion)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetMotion(id, motion));
	}

	public bool TryGetMotion(BodyId id, out BodyMotion motion)
	{
		using (syncMonitor.Enter())
			return storage.TryGetMotion(id, out motion);
	}

	// ticks > 1 smooths a target that arrives less often than the world steps: the
	// body moves at constant velocity and lands on the last tick. A new target
	// restarts the countdown.
	public void SetKinematicTarget(BodyId id, Vector2D position, float rotation, int32 ticks = 1)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetKinematicTarget(id, position, rotation, 0, 0, ticks));
	}

	// Step motion: a dynamic body driven to a pose, velocity derived from the delta,
	// contacts still reported.
	public void SetStepTarget(BodyId id, Vector2D position, float rotation)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetStepTarget(id, position, rotation));
	}

	public void SetFreezeRotation(BodyId id, bool freezeRotation)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetFreezeRotation(id, freezeRotation));
	}

	public bool IsStatic(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsStatic(id);
	}

	public bool IsRotationFrozen(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsRotationFrozen(id);
	}

	public bool TryGetPosition(BodyId id, out Vector2D position)
	{
		using (syncMonitor.Enter())
			return storage.TryGetPosition(id, out position);
	}

	public bool TryGetRotation(BodyId id, out float rotation)
	{
		using (syncMonitor.Enter())
			return storage.TryGetRotation(id, out rotation);
	}

	public bool TryGetVelocity(BodyId id, out Vector2D velocity)
	{
		using (syncMonitor.Enter())
			return storage.TryGetVelocity(id, out velocity);
	}

	public bool TryGetAngularVelocity(BodyId id, out float angularVelocity)
	{
		using (syncMonitor.Enter())
			return storage.TryGetAngularVelocity(id, out angularVelocity);
	}

	public bool TryGetMass(BodyId id, out float mass)
	{
		using (syncMonitor.Enter())
			return storage.TryGetMass(id, out mass);
	}

	public bool TryGetMassMode(BodyId id, out MassMode mode)
	{
		using (syncMonitor.Enter())
			return storage.TryGetMassMode(id, out mode);
	}

	public bool TryGetGravityScale(BodyId id, out float gravityScale)
	{
		using (syncMonitor.Enter())
			return storage.TryGetGravityScale(id, out gravityScale);
	}

	public bool TryGetInertia(BodyId id, out float inertia)
	{
		using (syncMonitor.Enter())
			return storage.TryGetInertia(id, out inertia);
	}

	public bool TryGetCenterOfMass(BodyId id, out Vector2D centerOfMass)
	{
		using (syncMonitor.Enter())
			return storage.TryGetCenterOfMass(id, out centerOfMass);
	}

	public bool TryGetBodyAABB(BodyId id, out AABB aabb)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!storage.TryGetIndex(id, out index))
			{
				aabb = .(.Zero, .Zero);
				return false;
			}

			aabb = storage.ComputeAABB(index);
			return true;
		}
	}

	// Tight AABB of a body slot as of the last AABB refresh (slot index, not a handle).
	public AABB GetBodyAABBBySlot(int slot)
	{
		using (syncMonitor.Enter())
			return (slot >= 0 && slot < storage.bodyAABBs.Count) ? storage.bodyAABBs[slot] : .(.Zero, .Zero);
	}

	public AABB GetBodyAABB(BodyId id)
	{
		AABB aabb;
		if (TryGetBodyAABB(id, out aabb))
			return aabb;
		return .(.Zero, .Zero);
	}

	public void SetLinearDamping(BodyId id, float damping)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetLinearDamping(id, damping));
	}

	public void SetAngularDamping(BodyId id, float damping)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.SetAngularDamping(id, damping));
	}

	public bool TryGetLinearDamping(BodyId id, out float damping)
	{
		using (syncMonitor.Enter())
			return storage.TryGetLinearDamping(id, out damping);
	}

	public bool TryGetAngularDamping(BodyId id, out float damping)
	{
		using (syncMonitor.Enter())
			return storage.TryGetAngularDamping(id, out damping);
	}

	public void ApplyForce(BodyId id, Vector2D force)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyForce(id, force));
	}

	public void ApplyTorque(BodyId id, float torque)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyTorque(id, torque));
	}

	public void ApplyForceAtPoint(BodyId id, Vector2D force, Vector2D worldPoint)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyForceAtPoint(id, force, worldPoint));
	}

	public void ApplyImpulse(BodyId id, Vector2D impulse)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyImpulse(id, impulse));
	}

	public void ApplyImpulseAtPoint(BodyId id, Vector2D impulse, Vector2D worldPoint)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyImpulseAtPoint(id, impulse, worldPoint));
	}

	public void ApplyAngularImpulse(BodyId id, float angularImpulse)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ApplyAngularImpulse(id, angularImpulse));
	}

	public void ClearForces(BodyId id)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.ClearForces(id));
	}

	// Wakes without moving. True for any valid handle (static/kinematic bodies
	// never sleep, so waking them is a successful no-op).
	public bool WakeBody(BodyId id)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return CheckBodySetting(false, id);
			QueueLocal(PhysicsCommand.WakeBody(id));
			return true;
		}
	}

	public bool IsBodySleeping(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsSleeping(id);
	}

	public bool TryGetSleepTimer(BodyId id, out float seconds)
	{
		using (syncMonitor.Enter())
			return storage.TryGetSleepTimer(id, out seconds);
	}

	public int GetSleepingBodyCount()
	{
		using (syncMonitor.Enter())
		{
			int count = 0;
			for (int i = 0; i < storage.generations.Count; i++)
			{
				if (storage.active[i] && storage.flags[i].HasFlag(.IsSleeping))
					count++;
			}
			return count;
		}
	}

	// Number of body slots, including free slots. Diagnostics and tests walk
	// slots with GetBodyIdAtSlot().
	public int GetBodySlotCount()
	{
		using (syncMonitor.Enter())
			return storage.generations.Count;
	}

	public BodyId GetBodyIdAtSlot(int index)
	{
		using (syncMonitor.Enter())
		{
			if (index < 0 || index >= storage.generations.Count || !storage.active[index])
				return BodyId.Invalid;
			return storage.GetId(index);
		}
	}

	public bool TryGetBodyFilter(BodyId id, out CollisionFilter filter)
	{
		using (syncMonitor.Enter())
		{
			int index;
			if (!storage.TryGetIndex(id, out index))
			{
				filter = CollisionFilter.Default;
				return false;
			}

			filter = storage.GetCollisionFilter(index);
			return true;
		}
	}

	// Recomputes the broadphase candidate pairs for the current state and
	// copies the deterministically sorted canonical keys into the caller's list.
	// The headless brute-force check uses this instead of the pairs from
	// the last Step(), whose sleep flags may have changed during the tick.
	public int ComputeBroadphasePairs(List<uint64> destination)
	{
		using (syncMonitor.Enter())
		{
			storage.UpdateAABBs();
			treeBroadphase.Update(storage, joints);

			destination.Clear();
			List<uint64> active = treeBroadphase.pairs;
			for (int i = 0; i < active.Count; i++)
				destination.Add(active[i]);
			return destination.Count;
		}
	}

	// Reference full rebuild of the broadphase pairs, for tests that compare it
	// against the persistent list ComputeBroadphasePairs returns.
	public int ComputeBroadphasePairsFull(List<uint64> destination)
	{
		using (syncMonitor.Enter())
		{
			storage.UpdateAABBs();
			treeBroadphase.BuildPairsFull(storage, joints, destination);
			return destination.Count;
		}
	}

	public bool TryGetRenderTransform(BodyId id, float alpha, out Vector2D outPos, out float outRotation)
	{
		using (syncMonitor.Enter())
			return storage.TryGetRenderTransform(id, alpha, out outPos, out outRotation);
	}

	// Render pose between the previous step (alpha 0) and the current one (alpha 1).
	// A body spawned or teleported (SetPose/SetPosition/SetRotation) shows its
	// current pose at every alpha until the step after. Never affects the hash.
	public bool GetInterpolatedPose(BodyId id, float alpha, out BodyTransform pose)
	{
		pose = default;
		return TryGetRenderTransform(id, alpha, out pose.position, out pose.rotation);
	}

	// Deterministic lockstep/rollback entry point: the caller tags the mutation
	// with the tick it must be applied for and a sender-assigned sequence id.
	// Commands wait until the start of the Step() that reaches their targetTick,
	// where they are sorted by (targetTick, sequenceId) before any physics runs.
	public void QueueCommand(PhysicsCommand command)
	{
		using (syncMonitor.Enter())
		{
			if (command.type != .Fracture || HasFractureQueueSpace())
				commands.Enqueue(command);
			else
				Report(.InvalidSettings, "command ignored: fracture queue is full", command.body);
		}
	}

	public int GetPendingCommandCount()
	{
		using (syncMonitor.Enter())
			return commands.Count;
	}

	// Narrowphase query for a single pair, used by debug overlays and the
	// headless narrowphase checks. Callers must not retain the manifold across
	// steps because contact points and impulses are rebuilt every tick.
	public bool TryGetContact(BodyId bodyA, BodyId bodyB, out ContactManifold manifold)
	{
		using (syncMonitor.Enter())
			return CollisionDetector.Detect(storage, bodyA, bodyB, out manifold);
	}

	// Appends every contact manifold for the pair; chain bodies produce one per
	// overlapping segment (each carrying its (shapeIndex, segmentIndex) subKey).
	// The caller's list is cleared first and reused across calls.
	public int TryGetContacts(BodyId bodyA, BodyId bodyB, List<ContactManifold> manifolds)
	{
		using (syncMonitor.Enter())
		{
			manifolds.Clear();
			return CollisionDetector.DetectAll(storage, bodyA, bodyB, manifolds);
		}
	}

	// FNV-1a hash over the tick count, every active body in slot index order, the
	// shape pools and the warm-start impulse mirror; two worlds with bit-identical
	// state (including the cached impulses that drive the next tick) hash equally.
	public uint64 ComputeStateHash()
	{
		using (syncMonitor.Enter())
			return HashFluidState(HashSoftState(StateHasher.Compute(storage, shapes, joints, tickCount, warmStartImpulses, pairStates)));
	}

	public uint64 ComputeBodyStateHash()
	{
		using (syncMonitor.Enter())
			return StateHasher.ComputeBodies(storage, tickCount);
	}

	public uint64 ComputeShapeStateHash()
	{
		using (syncMonitor.Enter())
			return StateHasher.ComputeShapes(shapes);
	}

	// Captures the whole simulation state into the world's reusable snapshot
	// buffer. RestoreSnapshot() rewinds to that capture.
	public void SaveSnapshot()
	{
		using (syncMonitor.Enter())
			BuildState(snapshotBuffer);
	}

	public bool RestoreSnapshot()
	{
		using (syncMonitor.Enter())
			return RestoreBody(snapshotBuffer, restoreConfig: false);
	}

	// Everything derived from the restored arrays.
	private void FinishRestore(uint64 restoredTick)
	{
		tickCount = restoredTick;
		queryTreeStale = true;
		storage.hasNewBodies = false;
		eventBuffer.Clear();
		jointEvents.Clear();
		ClearFractureEvents();
		RebuildManifoldCache();
		RequeueJointBreaks();
	}

#if !STAMPEDE_NO_THREADS
	// Background wall-clock loop for the Example demo. Embedded hosts do not need
	// it: they call Step() themselves (see FixedStepAccumulator).
	public void Simulate()
	{
		if (running)
			return;

		stopwatch.Start();
		running = true;
		simThread = new Thread(new => physicsLoop);
		simThread.Start(false);
	}
#endif

	// Ends Simulate(); does nothing if it was never started.
	public void Stop()
	{
#if !STAMPEDE_NO_THREADS
		if (!running)
			return;

		running = false;
		if (simThread != null)
		{
			simThread.Join();
			DeleteAndNullify!(simThread);
		}
		stopwatch.Stop();
#endif
	}

#if !STAMPEDE_NO_THREADS
	private void physicsLoop()
	{
		double nextStepTime = stopwatch.Elapsed.TotalSeconds;

		while (running)
		{
			double now = stopwatch.Elapsed.TotalSeconds;
			if (now >= nextStepTime)
			{
				float deltaTime = fixedDeltaTime;
				Step(deltaTime);
				nextStepTime += deltaTime;

				if (now - nextStepTime > PhysicsSettings.MaxFrameTime)
					nextStepTime = now + deltaTime;
			}
			else
			{
				double remainingMs = (nextStepTime - now) * 1000.0;
				if (remainingMs > 2.0)
					Thread.Sleep((int32)(remainingMs - 1.5));
				else
					Thread.Yield();
			}
		}
	}
#endif

	// Stage context passed by pointer to the dispatch callbacks. Function pointers
	// and a shared read-only context (never a delegate) keep every DispatchRange
	// call allocation free.
	private struct StepContext
	{
		public BodyStorage storage;
		public ImpulseSolver solver;
		public AABB worldBounds;
		public bool useWorldBounds;
		public float maxCoordinate;
		public Vector2D gravity;
		public float deltaTime;
		public int subStep;
		public int subSteps;
		public int velocityIterations;
		public float restitutionThreshold;
		public float linearSleepThreshold;
		public float angularSleepThreshold;
		public List<int> movingSlots;
	}

	private struct NarrowphaseContext
	{
		public BodyStorage storage;
		public List<uint64> pairs;
		public List<List<ContactManifold>> slices;
		public List<int> sliceStarts;
		public PhysicsWorld world;
		public float speculativeDistance;
	}

	// Advances the simulation by one fixed step:
	//   1. parallel velocity integration (gravity/forces/damping),
	//   2. parallel AABB refresh and serial tree broadphase,
	//   3. parallel narrowphase slices merged in pair order,
	//   4. serial wake propagation, events and greedy constraint-graph coloring,
	//   5. color-major constraints, serial warm start, parallel per-color velocity
	//      iterations, parallel position integration, parallel per-color NGS,
	//   6. parallel rest-timer update, serial island sleep and the serial
	//      cache/render swap.
	// Every buffer used here is owned and reused, so a steady-state step performs
	// no heap allocation. Public so lockstep clients and deterministic test
	// harnesses can drive the world manually; Simulate() wraps it in a wall-clock
	// fixed-timestep loop for interactive demos.
	// Advances by this world's fixedDeltaTime.
	public void Step()
	{
		Step(fixedDeltaTime);
	}

	public void Step(float deltaTime)
	{
		StepInternal(deltaTime, null);
	}

	private ParticleResult StepInternal(float deltaTime, SoftRigidCoupling coupling)
	{
		using (syncMonitor.Enter())
		{
			if (!IsPositive(deltaTime))
			{
				Report(.InvalidTimeStep, "step skipped: deltaTime must be positive and finite");
				softBodies?.RejectStep();
				fluids?.Reject();
				return .InvalidInput;
			}
			if (coupling != null && softBodies != null)
				return .InvalidInput;
			if ((coupling != null || softBodies != null || fluids != null) && (deltaTime != fixedDeltaTime
				|| !ParticleStorage.[Friend]ValidSubstep(deltaTime / solverTunables.subSteps, worldGravity)))
			{
				softBodies?.RejectStep();
				fluids?.Reject();
				return .InvalidInput;
			}

			if (ccdWitnesses != null)
			{
				ccdWitnessCount = 0;
				stepDebugStats = .() { tick = tickCount + 1 };
			}
			BeginTimings();
			ClearFractureEvents();
			ApplyPendingCommands(tickCount, coupling);
			fluids?.CaptureStart();
			storage.hasNewBodies = false;
			queryTreeStale = true;

			StepContext context = .();
			context.storage = storage;
			context.solver = solver;
			context.worldBounds = worldBounds;
			context.useWorldBounds = useWorldBounds && worldBoundsMode == .Clamp;
			context.maxCoordinate = maxCoordinate;
			context.gravity = worldGravity;
			SolverSettings settings = solverTunables;
			int subSteps = settings.subSteps;
			float h = deltaTime / subSteps;
			context.deltaTime = h;
			context.subSteps = subSteps;
			context.velocityIterations = settings.velocityIterations;
			context.restitutionThreshold = settings.restitutionThreshold;
			context.linearSleepThreshold = settings.linearSleepThreshold;
			context.angularSleepThreshold = settings.angularSleepThreshold;
			jointSolver.jointRecovery = settings.jointRecovery;
			jointSolver.maxCorrection = settings.maxCorrection;
			solver.Configure(settings, h);

			// 1. Velocity integration on 1:1 body slots. Positions move after the
			// solver, so contacts are detected on start-of-tick transforms.
			ApplyEffectors(h);
			context.movingSlots = storage.MovingSlots;
			int32 movingCount = (int32)context.movingSlots.Count;
			jobs.DispatchRange(0, movingCount, => IntegrateVelocityMovingBody, &context);
			ApplyPlatformSnap();

			EndStage(.VelocityIntegration);

			// 2. AABB refresh (parallel), then the serial broadphase pass.
			// Joints with collideConnected == false drop their pair here.
			RefreshAABBs(&context);
			treeBroadphase.Update(storage, joints);

			EndStage(.Broadphase);

			// 3. Narrowphase over disjoint candidate-pair slices.
			eventBuffer.Clear();
			stepManifolds.Clear();
			int sliceCount = RunNarrowphase(settings.speculativeDistance);

			EndStage(.Narrowphase);

			// 4. Ordered merge: wake propagation, contact/sensor events and the solid
			// manifold list, all in candidate-pair order. Jointed bodies wake their
			// partners before the solver runs.
			if (settings.internalEdgeRemoval)
				CollectStaticNeighbors();
			MergeSolidManifolds(sliceCount, deltaTime);
			UpdatePairStates(sliceCount);
			WakeJointPartners();

			EndStage(.Merge);

			// 5. Assemble joint rows, build the combined coloring list (all contacts
			// by pair key, then all active joints by type/index) and run greedy
			// coloring over both.
			jointSolver.Assemble(storage, joints, h);
			jointSolver.BuildWeldPairs();
			BuildColoringItems();
			constraintGraph.AssignColors(storage, coloringItems);

			EndStage(.Coloring);

			// 6. Build solver constraints color-major and record every color's block
			// range. Each manifold, joint or anchored weld pair runs in one
			// worker callback.
			solver.Begin();
			colorBlockStarts.Clear();
			colorBlockStarts.Add(0);
			int colorCount = constraintGraph.ColorCount;
			for (int color = 0; color < colorCount; color++)
			{
				int itemStart = constraintGraph.GetColorStart(color);
				int itemEnd = constraintGraph.GetColorEnd(color);
				for (int position = itemStart; position < itemEnd; position++)
				{
					ConstraintItem item = constraintGraph.GetItem(position);
					if (item.kind == .Contact)
						solver.AddManifold(storage, stepManifolds[item.payload], item.payload, manifoldCache);
					else
						solver.AddJointBlock(jointSolver.GetRowStart(item.payload), jointSolver.GetRowCount(item.payload), item.payload, subSteps > 1);
				}
				colorBlockStarts.Add(solver.BlockCount);
			}

			EndStage(.ConstraintBuild);

			// 7-9, once per substep: warm start, velocity iterations, position
			// integration, position corrections. A color batch never contains two
			// manifolds that share a mutable body, so every dispatch writes disjoint
			// body state.
			for (int subStep = 0; subStep < subSteps; subStep++)
			{
				context.subStep = subStep;
				if (subStep > 0)
				{
					// Joint impulses carry over through the joint pools. Only the
					// last substep's break events survive.
					jointEvents.Clear();
					jointSolver.Publish(storage, joints, h, jointEvents);
					ApplyEffectors(h);
					jobs.DispatchRange(0, movingCount, => IntegrateVelocityMovingBody, &context);
					jointSolver.Assemble(storage, joints, h);
					solver.PrepareSubstep(storage);
				}

				solver.WarmStart(storage);
				SolveColors(&context, colorCount, settings.velocityIterations, => SolveVelocityBlockBody);

				EndStage(.VelocitySolve);

				// 8. Integrate positions (parallel), including world-bounds clamping.
				if (subStep == 0)
					CaptureContinuousStart();
				jobs.DispatchRange(0, movingCount, => IntegratePositionMovingBody, &context);

				EndStage(.PositionIntegration);

				// 9. Per-color parallel NGS position corrections.
				SolveColors(&context, colorCount, settings.positionIterations, => SolvePositionBlockBody);

				if (solver.soft)
				{
					solver.relaxing = true;
					SolveColors(&context, colorCount, settings.positionIterations, => SolveVelocityBlockBody);
					solver.relaxing = false;
				}

				EndStage(.PositionSolve);
			}

			if (ccdWitnesses != null)
			{
				stepDebugStats.contactPoints = solver.ConstraintCount;
				stepDebugStats.jointRows = jointSolver.RowCount;
				stepDebugStats.blocks = solver.BlockCount;
				stepDebugStats.colors = colorCount;
				solver.MeasureContactErrors(storage, out stepDebugStats.maxNormalVelocityError,
					out stepDebugStats.maxPenetrationBeyondSlop);
			}

			// Process time-of-impact responses and reachable sensor paths in serial order.
			SolveContinuous(deltaTime, settings);
			if (ccdWitnesses != null)
			{
				stepDebugStats.impacts = ccdImpacts;
				stepDebugStats.unresolved = ccdUnresolved;
			}
			EndStage(.Continuous);
			ParticleResult couplingResult = .Success;
			if (softBodies != null)
				couplingResult = softBodies.Solve(this, h, subSteps, worldGravity);
			else if (coupling != null)
				couplingResult = coupling.[Friend]Solve(h, subSteps, worldGravity);

			fluids?.Solve(h, subSteps, worldGravity, tickCount + 1);

			// 10. Publish impulses and the warm-start cache, evaluate sleep in
			// parallel, refresh AABBs and render buffers, advance the tick.
			solver.PublishImpulses(stepManifolds);
			PublishManifoldCache();
			RecordPlatforms();
			RecordSolidContacts(deltaTime);

			// Joint impulses, reaction forces and break events (deterministically
			// queued for tickCount + 1 so this tick's hash is unaffected).
			jointEvents.Clear();
			jointSolver.Publish(storage, joints, h, jointEvents);
			EnqueueJointBreaks();

			// Auto-sleep uses the post-solver velocity, so a body resting on a
			// contact still counts down instead of being kept awake by gravity.
			// The parallel pass only accumulates rest timers; the serial island
			// pass is what actually sleeps a connected pile atomically.
			context.deltaTime = deltaTime;
			jobs.DispatchRange(0, movingCount, => UpdateSleepMovingBody, &context);
			SleepIslands();
			RefreshAABBs(&context);

			storage.PublishRenderState();
			lastStepTime = stopwatch.Elapsed.TotalSeconds;
			tickCount++;
			EndStage(.Finalize);
			return couplingResult;
		}
	}

	// Every active body after a static changed, otherwise only the non-static ones.
	private void RefreshAABBs(StepContext* context)
	{
		if (storage.StaticAABBsStale)
		{
			jobs.DispatchRange(0, (int32)storage.generations.Count, => UpdateAABBBody, context);
			storage.MarkAABBsCurrent();
		}
		else
			jobs.DispatchRange(0, (int32)context.movingSlots.Count, => UpdateMovingAABBBody, context);
	}

	private static int32 MovingSlot(void* rawContext, int32 index) => (int32)((StepContext*)rawContext).movingSlots[index];
	private static void IntegrateVelocityMovingBody(void* context, int32 index) => IntegrateVelocityBody(context, MovingSlot(context, index));
	private static void IntegratePositionMovingBody(void* context, int32 index) => IntegratePositionBody(context, MovingSlot(context, index));
	private static void UpdateMovingAABBBody(void* context, int32 index) => UpdateAABBBody(context, MovingSlot(context, index));
	private static void UpdateSleepMovingBody(void* context, int32 index) => UpdateSleepBody(context, MovingSlot(context, index));

	private void SolveColors(StepContext* context, int colorCount, int iterations, function void(void*, int32) body)
	{
		for (int iteration = 0; iteration < iterations; iteration++)
		{
			for (int color = 0; color < colorCount; color++)
			{
				int start = colorBlockStarts[color];
				int rangeCount = colorBlockStarts[color + 1] - start;
				jobs.DispatchRange((int32)start, (int32)rangeCount, body, context);
			}
		}
	}

	// Narrowphase of the current candidate pairs into workerManifolds; returns the slice count.
	private int RunNarrowphase(float speculativeDistance = 0.0f)
	{
		int pairCount = treeBroadphase.pairs.Count;
		int sliceCount = ComputeSliceCount(pairCount);
		PrepareSlices(pairCount, sliceCount);

		NarrowphaseContext context = .();
		context.storage = storage;
		context.pairs = treeBroadphase.pairs;
		context.slices = workerManifolds;
		context.sliceStarts = sliceStarts;
		context.world = this;
		context.speculativeDistance = speculativeDistance;
		jobs.DispatchRange(0, (int32)sliceCount, => DetectManifoldsSlice, &context);
		return sliceCount;
	}

	// Kinematic and static bodies never collide among themselves, unless
	// reportFixedPairs asks for the reports (the solver skips massless pairs).
	private static bool NeverCollide(BodyStorage storage, int indexA, int indexB, bool reportFixedPairs)
	{
		bool fixedA = storage.motions[indexA] == .Kinematic || storage.flags[indexA].HasFlag(.IsStatic);
		bool fixedB = storage.motions[indexB] == .Kinematic || storage.flags[indexB].HasFlag(.IsStatic);
		if (reportFixedPairs && !(storage.flags[indexA].HasFlag(.IsStatic) && storage.flags[indexB].HasFlag(.IsStatic)))
			return false;
		return fixedA && fixedB;
	}

	// Spreads the candidate pairs over a bounded number of slices. More slices than
	// pool threads keep the pool's 16-element chunked claiming balanced, while each
	// slice still writes to its own list.
	private int ComputeSliceCount(int pairCount)
	{
		if (pairCount <= 0)
			return 0;
		if (jobs.WorkerCount == 0)
			return 1;
		return Math.Clamp(Math.Min(jobs.TotalThreadCount * SlicesPerWorker, pairCount), 1, workerManifolds.Count);
	}

	// Contiguous slice ranges. Integer division of pairCount * slice / sliceCount
	// is exact, deterministic and handles empty slices.
	private void PrepareSlices(int pairCount, int sliceCount)
	{
		sliceStarts.Resize(sliceCount + 1);
		if (sliceCount <= 0)
		{
			sliceStarts[0] = 0;
			return;
		}

		for (int slice = 0; slice <= sliceCount; slice++)
			sliceStarts[slice] = (int)((int64)pairCount * slice / sliceCount);
	}

	// One worker body per slice: clears the slice's reusable list and appends the
	// manifolds of every pair in the slice, preserving pair order.
	private static void DetectManifoldsSlice(void* rawContext, int32 sliceIndex)
	{
		NarrowphaseContext* context = (NarrowphaseContext*)rawContext;
		List<ContactManifold> manifolds = context.slices[sliceIndex];
		manifolds.Clear();

		int start = context.sliceStarts[sliceIndex];
		int end = context.sliceStarts[sliceIndex + 1];
		BodyStorage storage = context.storage;
		for (int pairIndex = start; pairIndex < end; pairIndex++)
		{
			uint64 pairKey = context.pairs[pairIndex];
			int indexA = BroadphaseTree.PairLowIndex(pairKey);
			int indexB = BroadphaseTree.PairHighIndex(pairKey);
			if (NeverCollide(storage, indexA, indexB, context.world.reportFixedPairs))
				continue;
			int first = manifolds.Count;
			CollisionDetector.DetectAll(storage, storage.GetId(indexA), storage.GetId(indexB), manifolds);
			if (context.speculativeDistance > 0.0f)
				context.world.AddSpeculative(indexA, indexB, context.speculativeDistance, manifolds, first);
		}
	}

	private void CaptureAwake()
	{
		// Static and free slots stay false until slot membership changes.
		if (awakeRevision != storage.staticRevision)
		{
			awakeAtMerge.Clear();
			awakeAtMerge.Count = storage.generations.Count;
			for (var awake in ref awakeAtMerge)
				awake = false;
			awakeRevision = storage.staticRevision;
		}
		for (int i in storage.MovingSlots)
			awakeAtMerge[i] = IsAwakeDynamic(i) || (storage.active[i] && storage.motions[i] == .Kinematic);
	}

	// Serial merge in slice order, which is exactly broadphase pair order. Wake
	// propagation, event emission and the solid manifold list are all built here so
	// none of them depends on which worker produced a manifold.
	private void MergeSolidManifolds(int sliceCount, float deltaTime)
	{
		CaptureAwake();

		for (int slice = 0; slice < sliceCount; slice++)
		{
			List<ContactManifold> manifolds = workerManifolds[slice];
			for (int manifoldIndex = 0; manifoldIndex < manifolds.Count; manifoldIndex++)
			{
				ContactManifold manifold = manifolds[manifoldIndex];
				if (manifold.pointCount <= 0)
					continue;

				if (manifold.isSensor)
				{
					RecordSensorEvent(manifold);
					continue;
				}

				if (solverTunables.internalEdgeRemoval)
				{
					bool kept = RemoveInternalEdge(ref manifold);
					if (!kept)
						manifold.pointCount = 0;
					// Pair states read the worker lists.
					manifolds[manifoldIndex] = manifold;
					if (!kept)
						continue;
				}

				if (!ModifyContact(ref manifold, deltaTime))
					continue;

				// Wake-on-touch: only an awake dynamic body that is genuinely
				// moving at the contact wakes a sleeping one, so a settled pile
				// does not wake itself ring by ring just because one body stirred.
				int indexA;
				int indexB;
				bool validA = storage.TryGetIndex(manifold.bodyA, out indexA);
				bool validB = storage.TryGetIndex(manifold.bodyB, out indexB);
				bool speculative = manifold.IsSpeculative;
				if (validA && validB && !speculative)
				{
					bool sleepingA = storage.IsSleeping(indexA);
					bool sleepingB = storage.IsSleeping(indexB);
					if (sleepingA != sleepingB)
					{
						int awakeIndex = sleepingA ? indexB : indexA;
						int sleepingIndex = sleepingA ? indexA : indexB;
						if (WouldMoveNeighbor(storage, awakeIndex, manifold, deltaTime / solverTunables.subSteps))
							storage.WakeBody(sleepingIndex);
					}
				}

				if (!speculative)
					eventBuffer.AddContact(manifold);
				stepManifolds.Add(manifold);
			}
		}
	}

	// Decides whether an awake body would actually move the sleeping one it touches.
	// Reconstructs the body's velocity from before this tick's gravity was added -
	// so a body merely resting on its neighbour reads as still - and asks whether
	// it is moving at the contact point faster than the sleep tolerance. Bodies
	// woken earlier in this same merge are excluded: they were not integrated and
	// would otherwise read as a phantom gravity fall and wake the next ring.
	private bool WouldMoveNeighbor(BodyStorage storage, int awakeIndex, ContactManifold manifold, float deltaTime)
	{
		if (awakeIndex < 0 || awakeIndex >= awakeAtMerge.Count || !awakeAtMerge[awakeIndex])
			return false;

		// A moving kinematic body wakes what it touches; its velocity is its own
		// (no damping or gravity to undo).
		Vector2D velocity = storage.velocities[awakeIndex];
		if (storage.motions[awakeIndex] != .Kinematic)
			velocity = velocity * (1.0f + storage.linearDampings[awakeIndex] * deltaTime)
				- worldGravity * storage.gravityScales[awakeIndex] * deltaTime;
		if (awakeIndex < effectorDeltas.Count)
			velocity -= effectorDeltas[awakeIndex];
		float angularVelocity = storage.angularVelocities[awakeIndex] * (1.0f + storage.angularDampings[awakeIndex] * deltaTime);

		Vector2D contactPoint = manifold.points[0].position;
		Vector2D r = contactPoint - storage.Com(awakeIndex);
		Vector2D contactVelocity = velocity + Vector2D.Cross(angularVelocity, r);

		float threshold = solverTunables.linearSleepThreshold;
		return contactVelocity.LengthSquared > threshold * threshold;
	}

	private static void IntegrateVelocityBody(void* rawContext, int32 index)
	{
		StepContext* context = (StepContext*)rawContext;
		BodyStorage storage = context.storage;
		if (!storage.active[index])
			return;

		BodyFlags flags = storage.flags[index];
		if (flags.HasFlag(.IsStatic) || flags.HasFlag(.IsSleeping) || flags.HasFlag(.OutOfWorld))
			return;

		if (context.subStep == 0)
		{
			storage.prevPositions[index] = storage.positions[index];
			storage.prevRotations[index] = storage.rotations[index];
		}

		// Kinematic: no dynamics. Step motion (dynamic with a target): no gravity or
		// forces either. A target sets the velocity that lands exactly on it.
		bool driven = storage.hasTargets[index];
		if (storage.motions[index] == .Kinematic || driven)
		{
			if (driven)
			{
				int remaining = context.subSteps * (storage.extras[index].targetDelay + 1) - context.subStep;
				float inverseRemaining = 1.0f / (context.deltaTime * remaining);
				// Land the origin on the target by moving the pivot to where it will be then.
				Vector2D targetOffset = storage.ComOffset(index);
				if (!flags.HasFlag(.FreezeRotation))
					targetOffset = targetOffset.Rotate(storage.targetRotations[index] - storage.rotations[index]);
				storage.velocities[index] = (storage.targetPositions[index] + targetOffset - storage.Com(index)) * inverseRemaining;
				storage.angularVelocities[index] = (storage.targetRotations[index] - storage.rotations[index]) * inverseRemaining;
				storage.forces[index] = .Zero;
				storage.torques[index] = 0.0f;
			}
			return;
		}

		bool freezeRotation = flags.HasFlag(.FreezeRotation);
		float deltaTime = context.deltaTime;

		Vector2D velocity = storage.velocities[index];
		velocity += (storage.forces[index] * storage.invMasses[index]
			+ context.gravity * storage.gravityScales[index]) * deltaTime;

		float angularVelocity = storage.angularVelocities[index];
		if (!freezeRotation)
			angularVelocity += storage.torques[index] * storage.invInertias[index] * deltaTime;

		velocity *= 1.0f / (1.0f + storage.linearDampings[index] * deltaTime);
		angularVelocity *= 1.0f / (1.0f + storage.angularDampings[index] * deltaTime);

		BodyStorage.ClampSpeeds(storage.extras[index], ref velocity, ref angularVelocity);
		if (flags.HasFlag(.LockX))
			velocity.x = 0.0f;
		if (flags.HasFlag(.LockY))
			velocity.y = 0.0f;

		storage.velocities[index] = velocity;
		storage.angularVelocities[index] = angularVelocity;

		// Forces act on every substep of the tick.
		if (context.subStep == context.subSteps - 1)
		{
			storage.forces[index] = .Zero;
			storage.torques[index] = 0.0f;
		}
	}

	private static void IntegratePositionBody(void* rawContext, int32 index)
	{
		StepContext* context = (StepContext*)rawContext;
		BodyStorage storage = context.storage;
		if (!storage.active[index])
			return;

		BodyFlags flags = storage.flags[index];
		if (flags.HasFlag(.IsStatic) || flags.HasFlag(.IsSleeping) || flags.HasFlag(.OutOfWorld))
			return;

		// The solver may have pushed velocity past a cap or into a locked axis.
		Vector2D stepVelocity = storage.velocities[index];
		float stepAngular = storage.angularVelocities[index];
		BodyStorage.ClampSpeeds(storage.extras[index], ref stepVelocity, ref stepAngular);
		if (flags.HasFlag(.LockX))
			stepVelocity.x = 0.0f;
		if (flags.HasFlag(.LockY))
			stepVelocity.y = 0.0f;
		storage.velocities[index] = stepVelocity;
		storage.angularVelocities[index] = stepAngular;

		storage.positions[index] += stepVelocity * context.deltaTime;

		if (!CheckCoordinateLimit(storage, index, context.maxCoordinate))
			return;

		if (!flags.HasFlag(.FreezeRotation))
		{
			float rotation = storage.rotations[index] + storage.angularVelocities[index] * context.deltaTime;
			// Keeps the last finite angle, like a body past the coordinate limit.
			if (!IsFinite(rotation))
			{
				StopOutOfWorld(storage, index);
				return;
			}
			storage.RotateAboutCom(index, rotation);
		}

		if (storage.motions[index] == .Kinematic || storage.hasTargets[index])
		{
			// Land exactly on the target; velocity stays so contacts see the motion.
			if (storage.hasTargets[index] && context.subStep == context.subSteps - 1)
			{
				if (storage.extras[index].targetDelay > 0)
					storage.extras[index].targetDelay--;
				else
				{
					storage.positions[index] = storage.targetPositions[index];
					storage.rotations[index] = storage.targetRotations[index];
				}
			}
			return;
		}

		// Each body clamps itself, so the world-bounds pass needs no barrier of its
		// own and stays deterministic per slot.
		if (context.useWorldBounds)
			ImpulseSolver.ResolveWorldBounds(storage, storage.GetId(index), context.worldBounds, context.velocityIterations, context.restitutionThreshold);
	}

	private static bool CheckCoordinateLimit(BodyStorage storage, int index, float limit)
	{
		// Written as !(<=) so NaN also trips the flag.
		Vector2D p = storage.positions[index];
		if (!(Math.Abs(p.x) <= limit && Math.Abs(p.y) <= limit))
		{
			storage.positions[index] = .(Math.Clamp(p.x == p.x ? p.x : 0.0f, -limit, limit), Math.Clamp(p.y == p.y ? p.y : 0.0f, -limit, limit));
			StopOutOfWorld(storage, index);
			return false;
		}
		return true;
	}

	private static void StopOutOfWorld(BodyStorage storage, int index)
	{
		storage.flags[index] = storage.flags[index] | .OutOfWorld;
		storage.velocities[index] = .Zero;
		storage.angularVelocities[index] = 0.0f;
	}

	private static void UpdateAABBBody(void* rawContext, int32 index)
	{
		StepContext* context = (StepContext*)rawContext;
		BodyStorage storage = context.storage;
		if (!storage.active[index])
			return;
		storage.bodyAABBs[index] = storage.ComputeAABB(index);
	}

	private static void UpdateSleepBody(void* rawContext, int32 index)
	{
		StepContext* context = (StepContext*)rawContext;
		context.storage.UpdateSleepTimer(index, context.deltaTime, context.linearSleepThreshold, context.angularSleepThreshold);
	}

	// One island per connected component of awake dynamic bodies linked by solid
	// contacts. Static bodies are not members (they cannot sleep), and sleeping
	// bodies are not members (wake-on-touch already woke anyone an awake body
	// actually touches). An island sleeps atomically once every member has been
	// resting for TimeToSleep, which is what stops a settled pile from waking
	// itself forever.
	// carried: join by the saved touching pairs instead of this step's manifolds.
	private void BuildSleepUnions(int count, bool carried = false)
	{
		sleepParents.Resize(count);
		sleepRootTimers.Resize(count);
		sleepPinnedRoots.Resize(count);
		// Only moving slots are ever joined or looked up.
		for (int i in storage.MovingSlots)
		{
			sleepParents[i] = i;
			sleepRootTimers[i] = float.MaxValue;
			sleepPinnedRoots[i] = false;
		}

		if (carried)
		{
			for (let pair in pairStates)
			{
				int indexA = (int)pair.slotA;
				int indexB = (int)pair.slotB;
				if (!pair.isSensor && indexA < count && indexB < count
					&& storage.generations[indexA] == pair.generationA && storage.generations[indexB] == pair.generationB
					&& CanAutoSleep(indexA) && CanAutoSleep(indexB))
					UnionSleep(indexA, indexB);
			}
		}
		else
		{
			for (int manifoldIndex = 0; manifoldIndex < stepManifolds.Count; manifoldIndex++)
			{
				ContactManifold manifold = stepManifolds[manifoldIndex];
				int indexA;
				int indexB;
				if (!storage.TryGetIndex(manifold.bodyA, out indexA))
					continue;
				if (!storage.TryGetIndex(manifold.bodyB, out indexB))
					continue;
				if (!CanAutoSleep(indexA) || !CanAutoSleep(indexB))
					continue;

				UnionSleep(indexA, indexB);
			}
		}

		// Joint edges make a jointed pair one island, so half of it can never
		// sleep while the other half drifts away.
		for (int jointIndex = 0; jointIndex < joints.metas.Count; jointIndex++)
		{
			JointMeta meta = joints.metas[jointIndex];
			if (!meta.active || !meta.flags.HasFlag(.Enabled))
				continue;
			if (!meta.bodyB.IsValid)
				continue;

			int indexA;
			int indexB;
			if (!storage.TryGetIndex(meta.bodyA, out indexA))
				continue;
			if (!storage.TryGetIndex(meta.bodyB, out indexB))
				continue;
			if (!IsAwakeDynamic(indexA) || !IsAwakeDynamic(indexB))
				continue;

			UnionSleep(indexA, indexB);
		}
	}

	private bool CanAutoSleep(int index)
	{
		return IsAwakeDynamic(index) && !storage.extras[index].disallowSleep;
	}

	private float SleepTimeFor(int index)
	{
		float seconds = storage.extras[index].sleepTime;
		return seconds > 0.0f ? seconds : PhysicsSettings.TimeToSleep;
	}

	// Explicit sleep puts the body's whole contact/joint island to sleep, so
	// neighbours are never left awake against a frozen body. Bodies with
	// allowSleep == false refuse. Uses the carried touching pairs, which saves keep.
	private void SleepBodyIsland(BodyId id)
	{
		int target;
		int count = storage.generations.Count;
		if (!storage.TryGetIndex(id, out target) || !CanAutoSleep(target))
			return;

		BuildSleepUnions(count, true);
		int root = FindSleepRoot(target);
		for (int i = 0; i < count; i++)
		{
			if (CanAutoSleep(i) && FindSleepRoot(i) == root)
				storage.SleepBody(i);
		}
	}

	// Tallow-form operation: 0 sleep, 1 wake, 2 query (true = asleep).
	// Returns false for an invalid handle or operation.
	public bool BodySleepOperation(BodyId id, int operation)
	{
		switch (operation)
		{
		case 0: return SleepBody(id);
		case 1: return WakeBody(id);
		case 2:
			using (syncMonitor.Enter())
				return storage.IsSleeping(id);
		default: return false;
		}
	}

	public bool SleepBody(BodyId id)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return CheckBodySetting(false, id);
			QueueLocal(PhysicsCommand.Simple(.SleepBody, id, 0.0f));
			return true;
		}
	}

	public void SetAllowSleep(BodyId id, bool allowSleep)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetAllowSleep, id, allowSleep ? 1.0f : 0.0f));
	}

	// 0 = default for each value; applies from the next step. Never wakes.
	public void SetSleepThresholds(BodyId id, float linearSpeed, float angularSpeed, float timeToSleep)
	{
		using (syncMonitor.Enter())
			QueueLocal(PhysicsCommand.Simple(.SetSleepThresholds, id, linearSpeed, angularSpeed, .(timeToSleep, 0.0f)));
	}

	public bool IsBodyAllowedToSleep(BodyId id)
	{
		using (syncMonitor.Enter())
		{
			BodyExtras value;
			return storage.TryGetExtras(id, out value) && !value.disallowSleep;
		}
	}

	private void SleepIslands()
	{
		int count = storage.generations.Count;
		if (count <= 0)
			return;

		BuildSleepUnions(count);

		for (int i in storage.MovingSlots)
		{
			if (!IsAwakeDynamic(i))
				continue;
			int root = FindSleepRoot(i);
			// Slack against this body's own time-to-sleep; a no-sleep body pins its
			// joint island instead of keeping contact neighbours awake.
			float slack = storage.sleepTimers[i] - SleepTimeFor(i);
			if (slack < sleepRootTimers[root])
				sleepRootTimers[root] = slack;
			if (storage.extras[i].disallowSleep)
				sleepPinnedRoots[root] = true;
		}

		// Springs, motors and active limits keep their island awake.
		for (int jointIndex = 0; jointIndex < joints.metas.Count; jointIndex++)
		{
			JointMeta meta = joints.metas[jointIndex];
			if (!meta.active || !meta.flags.HasFlag(.Enabled))
				continue;
			if (!meta.flags.HasFlag(.UseSpring) && !meta.flags.HasFlag(.EnableMotor) && !meta.flags.HasFlag(.EnableLimit))
				continue;

			int index;
			if (storage.TryGetIndex(meta.bodyA, out index) && IsAwakeDynamic(index))
				sleepPinnedRoots[FindSleepRoot(index)] = true;
			if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out index) && IsAwakeDynamic(index))
				sleepPinnedRoots[FindSleepRoot(index)] = true;
		}

		for (int i in storage.MovingSlots)
		{
			if (!CanAutoSleep(i))
				continue;
			int root = FindSleepRoot(i);
			if (!sleepPinnedRoots[root] && sleepRootTimers[root] >= 0.0f)
				storage.SleepBody(i);
		}
	}

	// Union by lowest slot keeps the parent tree deterministic; path compression
	// keeps the near-linear cost in practice.
	private void UnionSleep(int indexA, int indexB)
	{
		int rootA = FindSleepRoot(indexA);
		int rootB = FindSleepRoot(indexB);
		if (rootA == rootB)
			return;
		if (rootA < rootB)
			sleepParents[rootB] = rootA;
		else
			sleepParents[rootA] = rootB;
	}

	private int FindSleepRoot(int index)
	{
		int root = index;
		while (sleepParents[root] != root)
			root = sleepParents[root];

		int current = index;
		while (sleepParents[current] != current)
		{
			int next = sleepParents[current];
			sleepParents[current] = root;
			current = next;
		}
		return root;
	}

	private bool IsAwakeDynamic(int index)
	{
		return storage.active[index]
			&& !storage.flags[index].HasFlag(.IsStatic)
			&& storage.motions[index] != .Kinematic
			&& !storage.flags[index].HasFlag(.IsSleeping);
	}

	private bool CanWakeJointPartner(int index, JointType type)
	{
		return IsAwakeDynamic(index) || (type == .Weld && storage.motions[index] == .Kinematic
			&& (storage.velocities[index].LengthSquared > 0.0f || storage.angularVelocities[index] != 0.0f));
	}

	// A jointed body wakes its sleeping partner, iterating to a fixed point so a
	// whole chain wakes from one end. Bounded by the joint count.
	private void WakeJointPartners()
	{
		if (joints.metas.Count == 0)
			return;

		bool changed = true;
		int passes = 0;
		while (changed && passes <= joints.metas.Count)
		{
			changed = false;
			for (int jointIndex = 0; jointIndex < joints.metas.Count; jointIndex++)
			{
				JointMeta meta = joints.metas[jointIndex];
				if (!meta.active || !meta.flags.HasFlag(.Enabled))
					continue;
				if (!meta.bodyB.IsValid)
					continue;

				int indexA;
				int indexB;
				if (!storage.TryGetIndex(meta.bodyA, out indexA))
					continue;
				if (!storage.TryGetIndex(meta.bodyB, out indexB))
					continue;

				if (storage.IsSleeping(indexB) && CanWakeJointPartner(indexA, meta.type))
				{
					storage.WakeBody(indexB);
					changed = true;
				}
				else if (storage.IsSleeping(indexA) && CanWakeJointPartner(indexB, meta.type))
				{
					storage.WakeBody(indexA);
					changed = true;
				}
			}
			passes++;
		}
	}

	// Contacts first (pair-key order), then active joint blocks (type/index
	// order). This is the deterministic assembly order Section 1.3 requires.
	private void BuildColoringItems()
	{
		coloringItems.Clear();

		for (int manifoldIndex = 0; manifoldIndex < stepManifolds.Count; manifoldIndex++)
		{
			ContactManifold manifold = stepManifolds[manifoldIndex];
			int indexA;
			int indexB;
			if (!storage.TryGetIndex(manifold.bodyA, out indexA))
				indexA = -1;
			if (!storage.TryGetIndex(manifold.bodyB, out indexB))
				indexB = -1;

			ConstraintItem item = .();
			item.indexA = indexA;
			item.indexB = indexB;
			item.indexC = -1;
			item.indexD = -1;
			item.payload = manifoldIndex;
			item.kind = .Contact;
			coloringItems.Add(item);
		}

		for (int jointIndex = 0; jointIndex < joints.metas.Count; jointIndex++)
		{
			if (jointSolver.GetRowCount(jointIndex) <= 0)
				continue;

			// Reserve every body the block can write, including the leaf of an
			// anchored weld pair or the four slots of a coupled gear row.
			int indexA;
			int indexB;
			int indexC;
			int indexD;
			if (!jointSolver.TryGetRowBodySlots(jointIndex, out indexA, out indexB, out indexC, out indexD))
				continue;

			ConstraintItem item = .();
			item.indexA = indexA;
			item.indexB = indexB;
			item.indexC = indexC;
			item.indexD = indexD;
			item.payload = jointIndex;
			item.kind = .Joint;
			coloringItems.Add(item);
		}
	}

	// Break events were sorted by JointId in the publish phase, so the destroy
	// commands enter the queue in a deterministic order for tickCount + 1.
	private void EnqueueJointBreaks()
	{
		if (jointEvents.breakEvents.Count == 0)
			return;

		jointEvents.SortByJointId();
		totalJointBreakCount += jointEvents.breakEvents.Count;
		for (int i = 0; i < jointEvents.breakEvents.Count; i++)
		{
			ref JointBreakEvent event = ref jointEvents.breakEvents[i];
			int index = (int)event.joint.index;
			JointMeta meta = joints.metas[index];
			event.jointToken = joints.tokens[index];
			int bodyIndex;
			if (storage.TryGetIndex(meta.bodyA, out bodyIndex))
				event.tokenA = storage.tokens[bodyIndex];
			if (storage.TryGetIndex(meta.bodyB, out bodyIndex))
				event.tokenB = storage.tokens[bodyIndex];
			QueueJointBreak(event.joint, tickCount + 1);
		}
	}

	private void WakeJointBodies(JointId id)
	{
		int index;
		if (!joints.TryGetMeta(id, out index))
			return;

		JointMeta meta = joints.metas[index];
		int bodyIndex;
		if (storage.TryGetIndex(meta.bodyA, out bodyIndex))
			storage.WakeBody(bodyIndex);
		if (meta.bodyB.IsValid && storage.TryGetIndex(meta.bodyB, out bodyIndex))
			storage.WakeBody(bodyIndex);
	}

	private static void SolveVelocityBlockBody(void* rawContext, int32 blockIndex)
	{
		StepContext* context = (StepContext*)rawContext;
		context.solver.SolveVelocityBlockAt(context.storage, blockIndex);
	}

	private static void SolvePositionBlockBody(void* rawContext, int32 blockIndex)
	{
		StepContext* context = (StepContext*)rawContext;
		context.solver.SolvePositionBlockAt(context.storage, blockIndex);
	}

	private void RecordSensorEvent(ContactManifold manifold)
	{
		int indexA;
		int indexB;
		bool sensorA = storage.TryGetIndex(manifold.bodyA, out indexA) && shapes.metas[manifold.shapeA].isSensor;
		bool sensorB = storage.TryGetIndex(manifold.bodyB, out indexB) && shapes.metas[manifold.shapeB].isSensor;

		BodyId sensorBody = manifold.bodyA;
		BodyId otherBody = manifold.bodyB;
		if (!sensorA && sensorB)
		{
			sensorBody = manifold.bodyB;
			otherBody = manifold.bodyA;
		}

		eventBuffer.AddSensor(manifold, sensorBody, otherBody);
		RecordContacts(manifold);
	}

	// Replaces the warm-start cache with this tick's solved manifolds and fills the
	// flat snapshot mirror. Both structures are cleared and refilled without
	// allocating once their capacity has grown to the scene's contact count.
	private void PublishManifoldCache()
	{
		manifoldCache.Clear();
		warmStartImpulses.Clear();

		for (int i = 0; i < stepManifolds.Count; i++)
		{
			var manifold = ref stepManifolds[i];
			if (manifold.IsUntouched)
				continue;
			SetCacheEntry(ContactManifold.ComputeCacheKey(manifold.pairKey, manifold.subKey), manifold);

			for (int pointIndex = 0; pointIndex < manifold.pointCount; pointIndex++)
			{
				var point = ref manifold.points[pointIndex];
				warmStartImpulses.Add(.(
					manifold.pairKey,
					manifold.subKey,
					point.featureId,
					point.position,
					point.normalImpulse,
					point.tangentImpulse));
			}
		}
	}

	private void SetCacheEntry(uint64 key, ContactManifold manifold)
	{
		uint64* existingKey;
		ContactManifold* existingValue;
		if (manifoldCache.TryGetRef(key, out existingKey, out existingValue))
		{
			*existingValue = manifold;
			return;
		}

		manifoldCache.Add(key, manifold);
	}

	// Snapshot restore path: rebuilds manifoldCache from the restored flat impulse
	// list. Points of one manifold arrive consecutively because PublishManifoldCache
	// emits them in manifold order.
	private void RebuildManifoldCache()
	{
		manifoldCache.Clear();

		bool hasCurrent = false;
		uint64 currentKey = 0;
		ContactManifold current = .();

		for (int i = 0; i < warmStartImpulses.Count; i++)
		{
			var impulse = warmStartImpulses[i];
			uint64 key = ContactManifold.ComputeCacheKey(impulse.pairKey, impulse.subKey);

			if (!hasCurrent || key != currentKey)
			{
				if (hasCurrent)
					SetCacheEntry(currentKey, current);

				current = .();
				current.pairKey = impulse.pairKey;
				current.subKey = impulse.subKey;
				currentKey = key;
				hasCurrent = true;
			}

			if (current.pointCount >= ContactManifold.MaxPoints)
				continue;

			ContactPoint point = .();
			point.featureId = impulse.featureId;
			point.position = impulse.position;
			point.normalImpulse = impulse.normalImpulse;
			point.tangentImpulse = impulse.tangentImpulse;
			current.points[current.pointCount] = point;
			current.pointCount++;
		}

		if (hasCurrent)
			SetCacheEntry(currentKey, current);
	}

	// Local mutations keep the classic "set then read" behavior: the command is
	// tagged with the current tick and applied immediately outside a step.
	// Deterministic callers use QueueCommand with explicit (targetTick, sequenceId).
	// Local calls apply at once and never flush the queue: queued commands wait
	// for Step(), so their arrival time cannot change the order.
	private void QueueLocal(PhysicsCommand command)
	{
		commands.NextSequenceId(); // Still counted: later queued fractures keep their ids.
		ApplyCommand(command, null);
	}

	private void ApplyPendingCommands(uint64 tick, SoftRigidCoupling coupling = null)
	{
		var due = commands.ExtractDue(tick);
		for (int i = 0; i < due.Count; i++)
		{
			let command = due[i];
			if (command.type == .Fracture && (fractureEvents?.Count ?? 0) == MaxFracturesPerTick)
				commands.Enqueue(command);
			else
				ApplyCommand(command, coupling);
		}
	}

	private void ApplyCommand(PhysicsCommand command, SoftRigidCoupling coupling)
	{
		if (!CheckCommand(command))
			return;

		switch (command.type)
		{
		case .SetPosition:
			storage.SetPosition(command.body, command.vector);
			queryTreeStale = true;
		case .SetRotation:
			storage.SetRotation(command.body, command.scalar);
			queryTreeStale = true;
		case .SetPose:
			if (command.boolValue)
				TeleportCarrying(command.body, command.vector, command.scalar);
			else
				TeleportBody(command.body, command.vector, command.scalar);
		case .SetVelocity:
			storage.SetVelocity(command.body, command.vector);
		case .SetAngularVelocity:
			storage.SetAngularVelocity(command.body, command.scalar);
		case .SetMass:
			storage.SetMass(command.body, command.scalar);
		case .SetMassProperties:
			storage.SetMassProperties(command.body, command.scalar, command.vector, command.scalar2);
		case .SetCentreOfMass:
			storage.SetCentreOfMass(command.body, command.vector);
		case .SetAdditionalMass:
			storage.SetAdditionalMass(command.body, command.scalar);
		case .SetSpeedLimits:
			storage.SetSpeedLimits(command.body, command.scalar, command.scalar2);
		case .SetPositionLocks:
			storage.SetPositionLocks(command.body, command.scalar != 0.0f, command.scalar2 != 0.0f);
		case .SetMassFromDensity:
			storage.SetMassFromDensity(command.body);
		case .SetShapeDensity:
			storage.SetShapeDensity(command.shape, command.scalar);
		case .SetGravityScale:
			storage.SetGravityScale(command.body, command.scalar);
		case .SetStatic:
			storage.SetStatic(command.body, command.boolValue);
		case .SetMotion:
			storage.SetMotion(command.body, (BodyMotion)(int)command.scalar);
		case .SetKinematicTarget:
			storage.SetKinematicTarget(command.body, command.vector, command.scalar, (int32)command.scalar2 + 1);
		case .SetStepTarget:
			storage.SetStepTarget(command.body, command.vector, command.scalar);
		case .SetFreezeRotation:
			storage.SetFreezeRotation(command.body, command.boolValue);
		case .SetLinearDamping:
			storage.SetLinearDamping(command.body, command.scalar);
		case .SetAngularDamping:
			storage.SetAngularDamping(command.body, command.scalar);
		case .ApplyForce:
			storage.ApplyForce(command.body, command.vector);
		case .ApplyTorque:
			storage.ApplyTorque(command.body, command.scalar);
		case .ApplyForceAtPoint:
			storage.ApplyForceAtPoint(command.body, command.vector, command.point);
		case .ApplyImpulse:
			storage.ApplyImpulse(command.body, command.vector);
		case .ApplyImpulseAtPoint:
			storage.ApplyImpulseAtPoint(command.body, command.vector, command.point);
		case .ApplyAngularImpulse:
			storage.ApplyAngularImpulse(command.body, command.scalar);
		case .ClearForces:
			storage.ClearForces(command.body);
		case .WakeBody:
			storage.WakeBody(command.body);
		case .SleepBody:
			SleepBodyIsland(command.body);
		case .SetAllowSleep:
			storage.SetAllowSleep(command.body, command.scalar != 0.0f);
		case .SetSleepThresholds:
			storage.SetSleepThresholds(command.body, command.scalar, command.scalar2, command.vector.x);
		case .DestroyBody:
			// A sleeping body must fall when its last support disappears. Use the
			// carried contact identities so a reused slot cannot wake a new body.
			for (let pair in pairStates)
			{
				if (pair.isSensor)
					continue;
				if (pair.slotA == command.body.index && pair.generationA == command.body.generation)
					storage.WakeBody(.(pair.slotB, pair.generationB));
				else if (pair.slotB == command.body.index && pair.generationB == command.body.generation)
					storage.WakeBody(.(pair.slotA, pair.generationA));
			}
			joints.DestroyJointsOfBody(command.body);
			storage.Destroy(command.body);
			softBodies?.PruneRigidReferences(this);
			fluids?.Prune();
		case .Fracture:
			ApplyFracture(command, coupling ?? softBodies?.coupling);
		case .RemoveShape:
			storage.RemoveShape(command.shape);
			softBodies?.PruneRigidReferences(this);
			fluids?.Prune();
		case .CreateJoint:
			joints.ApplyCreateJoint(command.joint, command.jointDef);
		case .CreateRevoluteJoint:
			joints.ApplyCreateRevoluteJoint(command.joint, command.revoluteDef);
		case .CreatePrismaticJoint:
			joints.ApplyCreatePrismaticJoint(command.joint, command.prismaticDef);
		case .CreateWheelJoint:
			joints.ApplyCreateWheelJoint(command.joint, command.wheelDef);
		case .CreateWeldJoint:
			joints.ApplyCreateWeldJoint(command.joint, command.weldDef);
		case .CreateFrictionJoint:
			joints.ApplyCreateFrictionJoint(command.joint, command.frictionDef);
		case .CreateMotorJoint:
			joints.ApplyCreateMotorJoint(command.joint, command.motorDef);
		case .CreatePulleyJoint:
			joints.ApplyCreatePulleyJoint(command.joint, command.pulleyDef);
		case .CreateGearJoint:
			joints.ApplyCreateGearJoint(command.joint, command.gearDef);
		case .CreateGrooveJoint:
			joints.ApplyCreateGrooveJoint(command.joint, command.grooveDef);
		case .CreateRatchetJoint:
			joints.ApplyCreateRatchetJoint(command.joint, command.ratchetDef);
		case .CreateGenericJoint:
			joints.ApplyCreateGenericJoint(command.joint, command.genericDef);
		case .CreateMouseJoint:
			joints.ApplyCreateMouseJoint(command.joint, command.mouseDef);
		case .CreateDampedRotarySpring:
			joints.ApplyCreateAuxJoint(command.joint, command.auxDef);
		case .CreateRotaryLimit:
			joints.ApplyCreateAuxJoint(command.joint, command.auxDef);
		case .CreateSimpleMotor:
			joints.ApplyCreateAuxJoint(command.joint, command.auxDef);
		case .DestroyJoint:
			WakeJointBodies(command.joint);
			joints.Destroy(command.joint);
		case .SetJointAnchors, .SetJointAxis, .SetJointFrames:
			ApplyJointEdit(command);
		case .SetJointEnabled:
			WakeJointBodies(command.joint);
			joints.SetEnabled(command.joint, command.boolValue);
		case .SetJointBreakThresholds:
			joints.SetBreakThresholds(command.joint, command.scalar, command.scalar2);
		case .ConfigureJoint:
			// Revalidated here: queued (networked) commands skip ConfigureJoint().
			if (ValidateJointControls(command.joint, command.jointControls) == .None)
			{
				WakeJointBodies(command.joint);
				joints.Configure(command.joint, command.jointControls);
			}
			else
				Report(.InvalidJointSettings, "command ignored: invalid joint controls");
		case .SetJointMotor:
			WakeJointBodies(command.joint);
			joints.SetMotor(command.joint, command.boolValue, command.scalar, command.scalar2);
		case .SetJointLimits:
			WakeJointBodies(command.joint);
			joints.SetLimits(command.joint, command.boolValue, command.scalar, command.scalar2);
		case .SetJointSuspension:
			WakeJointBodies(command.joint);
			joints.SetSuspension(command.joint, command.scalar, command.scalar2);
		case .SetJointWeldSoftness:
			WakeJointBodies(command.joint);
			joints.SetWeldSoftness(command.joint, command.scalar, command.scalar2);
		case .SetJointFrictionLimits:
			WakeJointBodies(command.joint);
			joints.SetFrictionLimits(command.joint, command.scalar, command.scalar2);
		case .SetJointMotorTarget:
			WakeJointBodies(command.joint);
			joints.SetMotorJointTarget(command.joint, command.vector, command.scalar, command.scalar2);
		case .SetJointMotorLimits:
			WakeJointBodies(command.joint);
			joints.SetMotorJointLimits(command.joint, command.scalar, command.scalar2);
		case .SetJointTarget:
			WakeJointBodies(command.joint);
			joints.SetTarget(command.joint, command.vector);
		case .WakeJoint:
			WakeJointBodies(command.joint);
		default:
			break;
		}

		switch (command.type)
		{
		case .CreateJoint, .CreateRevoluteJoint, .CreateMouseJoint, .CreateDampedRotarySpring, .CreateRotaryLimit,
			.CreateSimpleMotor, .CreatePrismaticJoint, .CreateWheelJoint, .CreateWeldJoint, .CreateFrictionJoint,
			.CreateMotorJoint, .CreatePulleyJoint, .CreateGearJoint, .CreateGrooveJoint, .CreateRatchetJoint,
			.CreateGenericJoint:
			Checked(command.joint);
		default:
		}
	}

	public ~this()
	{
		Stop();

		// The outer list only deletes its own storage; the per-slice lists are
		// owned here.
		for (int i = 0; i < workerManifolds.Count; i++)
			delete workerManifolds[i];
		workerManifolds.Clear();
	}
}

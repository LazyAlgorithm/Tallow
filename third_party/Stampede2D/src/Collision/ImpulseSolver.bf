using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Joints;
using Stampede2D;

namespace Stampede2D.Collision;

// One contact point prepared for the sequential impulse velocity solve and the
// non-linear Gauss-Seidel position solve. Effective masses and the contact
// anchors are precomputed once per tick; the iterations only read velocities and
// positions from the storage.
public struct ContactConstraint
{
	public int indexA;
	public int indexB;
	// Cached at build: sleep state and held bodies cannot change while solving.
	public float invMassA;
	public float invMassB;
	public float invInertiaA;
	public float invInertiaB;
	public int manifoldIndex;
	public int pointIndex;
	public Vector2D normal;          // From bodyB toward bodyA
	public Vector2D tangent;         // Perpendicular to the normal, fixed per manifold
	public Vector2D anchorA;         // contact point - bodyA position at tick start
	public Vector2D anchorB;         // contact point - bodyB position at tick start
	public Vector2D startPositionA;
	public Vector2D startPositionB;
	public float startRotationA;
	public float startRotationB;
	public float separation;         // Positive overlap depth at tick start
	public float friction;
	public float tangentSpeed;       // Conveyor speed added in the friction row
	public float normalMass;
	public float tangentMass;
	public float normalImpulse;      // Total accumulated normal impulse
	public float tangentImpulse;     // Total accumulated tangent impulse
	public float rollingImpulse;     // Total accumulated rolling-resistance impulse this tick
	public float rollingDrag;        // Pair angular drag that drives rolling resistance (0 disables)
	public float rollingRadius;      // Effective lever arm of the rolling torque
	public float restitutionBias;    // Target separation velocity from restitution (negative: allowed approach)
}

// Which row array a block addresses. Contact blocks index ContactConstraint
// entries (one normal + one friction constraint per point); joint blocks index
// the JointSolver's shared ConstraintRow array.
public enum ConstraintBlockKind : uint8
{
	Contact = 0,
	Joint = 1
}

// The unified block unit shared by contacts and joints. A block is the smallest
// unit the parallel solver may hand to one worker: the two points of a manifold,
// or every row of one joint, share a body pair and must stay on one thread. The
// world fills this list color-major and dispatches one color range at a time.
public struct ConstraintBlock
{
	public int start;
	public int count;
	public ConstraintBlockKind kind;
	public int joint;                // Joint index of a joint block
	public float normalCoupling;     // Off-diagonal effective inverse mass
	public float inverseDeterminant; // Zero for scalar normal solving
}

// Shared row representation for joint constraints: a 2D linear Jacobian plus an
// angular Jacobian per body, an effective mass, bias/gamma softness, and an
// accumulated-impulse clamp. Contacts use specialized normal and friction rows.
//
// Most rows touch one or two bodies. A Gear joint is the exception: it couples
// the coordinates of two referenced joints, so one row can weight up to four
// bodies. Slots C and D stay -1 for every other row; ConstraintRow.New() is the
// only safe constructor because a plain default leaves indexC/indexD == 0.
public struct ConstraintRow
{
	public int indexA;                  // Body slot, -1 for a world anchor
	public int indexB;
	public int indexC;                  // Third/fourth body of a multi-body row
	public int indexD;
	public Vector2D linearA;            // Jacobian linear part for body A
	public Vector2D linearB;
	public Vector2D linearC;
	public Vector2D linearD;
	public float angularA;              // Jacobian angular part for body A
	public float angularB;
	public float angularC;
	public float angularD;
	public float effectiveMass;
	public float bias;                  // Velocity bias (spring / softness)
	public float gamma;                 // Soft-constraint gamma (0 for rigid rows)
	public float lowerImpulse;          // Accumulated-impulse clamp
	public float upperImpulse;
	public float accumulatedImpulse;    // Warm-started total impulse

	public static ConstraintRow New()
	{
		ConstraintRow row = .();
		row.indexA = -1;
		row.indexB = -1;
		row.indexC = -1;
		row.indexD = -1;
		return row;
	}
}

// Warm-started sequential impulse solver. The world builds constraints once per
// tick (effective masses + cached impulses), runs the velocity iterations, then
// integrates positions and runs the NGS position iterations. Every buffer is
// owned by the solver and reused, so a steady-state Step() does not allocate.
public class ImpulseSolver
{
	const float Epsilon = 0.00001f;

	// NGS position recovery: each iteration removes a fraction of the remaining
	// penetration beyond LinearSlop, capped so a deep overlap cannot shoot bodies
	// apart in a single pass.
	const float PositionRecovery = 0.2f;
	// Conditioned two-point faces resist tipping during the velocity solve.
	// Recover more of their residual compression before the stack can sleep.
	const float FacePositionRecovery = 0.3f;

	// Tunables, set by Configure before each tick.
	private float maxCorrection = 0.2f;
	private float restitutionThreshold = 0.25f;
	private float stepTime;
	private bool speculative;
	private bool impactOnly;
	private int impactFixedA = -1;
	private int impactFixedB = -1;
	// Soft contact coefficients (Box2D soft step); soft == false means rigid.
	public bool soft { get; private set; }
	private float biasRate;
	private float massScale;
	private float impulseScale;
	// Set during the relaxation passes that follow a soft solve.
	public bool relaxing;

	// Warm-start point matching tolerance (squared meters). Feature ids identify
	// the same contact across ticks; this is only the fallback when they change.
	const float WarmStartMatchDistanceSq = 0.01f;

	private List<ContactConstraint> constraints = new .() ~ delete _;

	// Constraint ranges produced by each manifold that added at least one
	// constraint. Blocks are the unit of per-color parallel dispatch.
	private List<ConstraintBlock> blocks = new .() ~ delete _;

	// Non-owning reference to the joint row storage. Set once by PhysicsWorld;
	// joint blocks in "blocks" index this solver's ConstraintRow array.
	public JointSolver jointSolver;

	// Diagnostics: constraints built this tick, and how many of them found their
	// cached impulse from the previous tick.
	public int ConstraintCount => constraints.Count;
	public int BlockCount => blocks.Count;
	public int warmStartedCount = 0;

	public void Configure(SolverSettings settings, float deltaTime)
	{
		maxCorrection = settings.maxCorrection;
		restitutionThreshold = settings.restitutionThreshold;
		stepTime = deltaTime;
		speculative = settings.speculativeDistance > 0.0f;
		relaxing = false;
		soft = settings.contactHertz > 0.0f && deltaTime > 0.0f;
		if (soft)
		{
			float omega = PhysicsMath.TwoPi * Math.Min(settings.contactHertz, 0.25f / deltaTime);
			float a1 = 2.0f * settings.contactDampingRatio + deltaTime * omega;
			float a2 = deltaTime * omega * a1;
			impulseScale = 1.0f / (1.0f + a2);
			massScale = a2 * impulseScale;
			biasRate = omega / a1;
		}
	}

	// Before every substep after the first: constraints keep their anchors and
	// impulses, gaps shrink and joint rows were reassembled.
	public void PrepareSubstep(BodyStorage storage)
	{
		for (int i = 0; i < constraints.Count; i++)
		{
			var constraint = ref constraints[i];
			constraint.rollingImpulse = 0.0f;
			if (constraint.separation < 0.0f && constraint.restitutionBias <= 0.0f)
				constraint.restitutionBias = Math.Min(0.0f, CurrentSeparation(storage, constraint) - PhysicsSettings.LinearSlop * 0.5f) / stepTime;
		}

		for (int i = 0; i < blocks.Count; i++)
		{
			var block = ref blocks[i];
			if (block.kind != .Joint)
				continue;
			block.start = jointSolver.GetRowStart(block.joint);
			block.count = jointSolver.GetRowCount(block.joint);
		}
	}

	// Overlap depth (negative: gap) at the current transforms.
	[Inline]
	private static float CurrentSeparation(BodyStorage storage, ContactConstraint constraint)
	{
		Vector2D anchorA = constraint.anchorA.Rotate(storage.rotations[constraint.indexA] - constraint.startRotationA);
		Vector2D anchorB = constraint.anchorB.Rotate(storage.rotations[constraint.indexB] - constraint.startRotationB);
		Vector2D displacement = (storage.Com(constraint.indexA) - constraint.startPositionA) - (storage.Com(constraint.indexB) - constraint.startPositionB)
			+ (anchorA - constraint.anchorA) - (anchorB - constraint.anchorB);
		return constraint.separation - Vector2D.Dot(displacement, constraint.normal);
	}

	// Project the normal velocity error against the unilateral impulse bound.
	// Separating points with zero impulse have no error.
	public void MeasureContactErrors(BodyStorage storage, out float velocityError, out float penetration)
	{
		velocityError = 0.0f;
		penetration = 0.0f;
		for (let point in constraints)
		{
			let relative = RelativeVelocity(storage, point.indexA, point.indexB, point.anchorA, point.anchorB);
			float error = point.restitutionBias - Vector2D.Dot(relative, point.normal);
			velocityError = Math.Max(velocityError, point.normalImpulse > 0.0f ? Math.Abs(error) : error);
			penetration = Math.Max(penetration, CurrentSeparation(storage, point) - PhysicsSettings.LinearSlop);
		}
	}

	public void Begin()
	{
		constraints.Clear();
		blocks.Clear();
		warmStartedCount = 0;
	}

	// The CCD solver owns separate scratch rows and publishes no warm-start or
	// joint impulses. Prescribed and held bodies provide contact-point velocity.
	private void SolveImpact(BodyStorage storage, ContactManifold manifold, float threshold, int fixedA, int fixedB)
	{
		Begin();
		impactOnly = true;
		impactFixedA = fixedA;
		impactFixedB = fixedB;
		restitutionThreshold = threshold;
		AddManifold(storage, manifold, 0, null);
		for (int iteration < 16)
		{
			for (int i < constraints.Count)
				SolveVelocity(storage, ref constraints[i]);
		}
		impactFixedA = -1;
		impactFixedB = -1;
		impactOnly = false;
	}

	[Inline]
	private float ContactInvMass(BodyStorage storage, int index)
		=> index == impactFixedA || index == impactFixedB ? 0.0f : storage.SolverInvMass(index);

	[Inline]
	private float ContactInvInertia(BodyStorage storage, int index)
		=> index == impactFixedA || index == impactFixedB ? 0.0f : storage.SolverInvInertia(index);

	// Precomputes the effective masses for every point of the manifold and copies
	// the impulses cached by the previous tick. Sensors, static-only pairs and
	// invalid body handles add no constraints.
	public void AddManifold(BodyStorage storage, ContactManifold manifold, int manifoldIndex, Dictionary<uint64, ContactManifold> manifoldCache)
	{
		if (manifold.isSensor || manifold.pointCount <= 0)
			return;

		int indexA;
		int indexB;
		if (!storage.TryGetIndex(manifold.bodyA, out indexA))
			return;
		if (!storage.TryGetIndex(manifold.bodyB, out indexB))
			return;

		float invMassA = ContactInvMass(storage, indexA);
		float invMassB = ContactInvMass(storage, indexB);
		float invInertiaA = ContactInvInertia(storage, indexA);
		float invInertiaB = ContactInvInertia(storage, indexB);
		if (invMassA + invMassB + invInertiaA + invInertiaB <= Epsilon)
			return;

		float rotationA = storage.rotations[indexA];
		float rotationB = storage.rotations[indexB];

		Vector2D normal = manifold.normal;
		Vector2D tangent = normal.Perp;

		// Rolling resistance follows the dynamic body's angular drag, so setting
		// that drag to zero leaves the body free to spin. It applies where a round
		// body rolls on another shape; flat dynamic-dynamic contacts (the faces of
		// a box stack) are left alone so the stack stays stable.
		float dragA = storage.angularDampings[indexA];
		float dragB = storage.angularDampings[indexB];
		float rollingDrag;
		bool rollingSurface = manifold.typeA == .Circle || manifold.typeA == .Capsule
			|| manifold.typeB == .Circle || manifold.typeB == .Capsule;
		if (impactOnly || !rollingSurface || (invInertiaA == 0.0f && invInertiaB == 0.0f))
			rollingDrag = 0.0f;
		else if (invInertiaA == 0.0f)
			rollingDrag = dragB;
		else if (invInertiaB == 0.0f)
			rollingDrag = dragA;
		else
			rollingDrag = Math.Min(dragA, dragB);

		ContactManifold cached = .();
		bool hasCached = manifoldCache != null && manifoldCache.TryGetValue(ContactManifold.ComputeCacheKey(manifold.pairKey, manifold.subKey), out cached);

		int blockStart = constraints.Count;
		for (int pointIndex = 0; pointIndex < manifold.pointCount; pointIndex++)
		{
			ContactPoint point = manifold.points[pointIndex];

			ContactConstraint constraint = .();
			constraint.indexA = indexA;
			constraint.indexB = indexB;
			constraint.invMassA = invMassA;
			constraint.invMassB = invMassB;
			constraint.invInertiaA = invInertiaA;
			constraint.invInertiaB = invInertiaB;
			constraint.manifoldIndex = manifoldIndex;
			constraint.pointIndex = pointIndex;
			constraint.normal = normal;
			constraint.tangent = tangent;
			Vector2D comA = storage.Com(indexA);
			Vector2D comB = storage.Com(indexB);
			constraint.anchorA = point.position - comA;
			constraint.anchorB = point.position - comB;
			constraint.startPositionA = comA;
			constraint.startPositionB = comB;
			constraint.startRotationA = rotationA;
			constraint.startRotationB = rotationB;
			constraint.separation = speculative ? point.penetration : Math.Max(0.0f, point.penetration);
			constraint.friction = manifold.friction;
			constraint.tangentSpeed = manifold.tangentSpeed;
			constraint.rollingDrag = rollingDrag;
			constraint.rollingImpulse = 0.0f;

			// The rolling lever is the contact arm around the body that actually
			// spins; a static partner's arm reaches from its far-off origin and must
			// not inflate the torque.
			if (invInertiaA == 0.0f && invInertiaB == 0.0f)
				constraint.rollingRadius = 0.0f;
			else if (invInertiaA == 0.0f)
				constraint.rollingRadius = constraint.anchorB.Length;
			else if (invInertiaB == 0.0f)
				constraint.rollingRadius = constraint.anchorA.Length;
			else
				constraint.rollingRadius = Math.Min(constraint.anchorA.Length, constraint.anchorB.Length);

			float rnA = Vector2D.Cross(constraint.anchorA, normal);
			float rnB = Vector2D.Cross(constraint.anchorB, normal);
			float normalK = invMassA + invMassB + invInertiaA * rnA * rnA + invInertiaB * rnB * rnB;
			if (normalK <= Epsilon)
				continue;
			constraint.normalMass = 1.0f / normalK;

			float rtA = Vector2D.Cross(constraint.anchorA, tangent);
			float rtB = Vector2D.Cross(constraint.anchorB, tangent);
			float tangentK = invMassA + invMassB + invInertiaA * rtA * rtA + invInertiaB * rtB * rtB;
			constraint.tangentMass = tangentK > Epsilon ? 1.0f / tangentK : 0.0f;

			// Restitution target: bounce a body that approached faster than the
			// resting threshold, and keep resting contacts dead still.
			Vector2D relativeVelocity = RelativeVelocity(storage, indexA, indexB, constraint.anchorA, constraint.anchorB);
			float approachSpeed = Vector2D.Dot(relativeVelocity, normal);
			constraint.restitutionBias = approachSpeed < -restitutionThreshold ? -manifold.restitution * approachSpeed : 0.0f;
			// A gap may close this step, plus half a slop so the next tick sees every
			// corner of a flat landing as touching; unless the bounce is already due.
			if (constraint.separation < 0.0f && !(constraint.restitutionBias > 0.0f && -approachSpeed * stepTime > -constraint.separation))
				constraint.restitutionBias = (constraint.separation - PhysicsSettings.LinearSlop * 0.5f) / stepTime;

			if (hasCached)
			{
				int cachedPoint = FindCachedPoint(cached, point);
				if (cachedPoint >= 0)
				{
					constraint.normalImpulse = cached.points[cachedPoint].normalImpulse;
					constraint.tangentImpulse = cached.points[cachedPoint].tangentImpulse;
					warmStartedCount++;
				}
			}

			constraints.Add(constraint);
		}

		if (constraints.Count > blockStart)
		{
			ConstraintBlock block = .();
			block.start = blockStart;
			block.count = constraints.Count - blockStart;
			block.kind = .Contact;
			if (block.count == 2 && !soft && !impactOnly)
			{
				var first = ref constraints[blockStart];
				var second = ref constraints[blockStart + 1];
				float coupling = invMassA + invMassB
					+ invInertiaA * Vector2D.Cross(first.anchorA, normal) * Vector2D.Cross(second.anchorA, normal)
					+ invInertiaB * Vector2D.Cross(first.anchorB, normal) * Vector2D.Cross(second.anchorB, normal);
				float diagonalProduct = 1.0f / (first.normalMass * second.normalMass);
				float determinant = diagonalProduct - coupling * coupling;
				// Coincident points and locked rotation can make both rows redundant.
				if (determinant > 0.001f * diagonalProduct && determinant <= float.MaxValue)
				{
					block.normalCoupling = coupling;
					block.inverseDeterminant = 1.0f / determinant;
				}
			}
			blocks.Add(block);
		}
	}

	// Appends one joint block covering [rowStart, rowStart + rowCount) in the
	// JointSolver's rows. Joint rows are assembled before the color-major block
	// build, so this only records the range in solve order.
	// keepEmpty: substeps may give a joint rows later in the tick.
	public void AddJointBlock(int rowStart, int rowCount, int joint = -1, bool keepEmpty = false)
	{
		if (rowCount <= 0 && !keepEmpty)
			return;

		ConstraintBlock block = .();
		block.start = rowStart;
		block.count = rowCount;
		block.kind = .Joint;
		block.joint = joint;
		blocks.Add(block);
	}

	// Matches a fresh contact point against the manifold cached last tick. Feature
	// ids are stable across ticks; the nearest-position fallback covers features
	// that flip when the reference face changes.
	private static int FindCachedPoint(ContactManifold cached, ContactPoint point)
	{
		for (int i = 0; i < cached.pointCount; i++)
		{
			if (cached.points[i].featureId == point.featureId)
				return i;
		}

		int bestIndex = -1;
		float bestDistanceSq = WarmStartMatchDistanceSq;
		for (int i = 0; i < cached.pointCount; i++)
		{
			float distanceSq = (cached.points[i].position - point.position).LengthSquared;
			if (distanceSq < bestDistanceSq)
			{
				bestDistanceSq = distanceSq;
				bestIndex = i;
			}
		}
		return bestIndex;
	}

	// Applies the cached impulses before the first velocity iteration. Warmer
	// starting is what keeps a tall stack from sagging under its own weight.
	public void WarmStart(BodyStorage storage)
	{
		for (int i = 0; i < constraints.Count; i++)
		{
			var constraint = ref constraints[i];
			Vector2D impulse = constraint.normal * constraint.normalImpulse
				+ constraint.tangent * constraint.tangentImpulse;
			ApplyImpulse(storage, constraint, impulse);
		}

		if (jointSolver != null)
			jointSolver.WarmStart(storage);
	}

	public void SolveVelocities(BodyStorage storage)
	{
		for (int iteration = 0; iteration < PhysicsSettings.VelocityIterations; iteration++)
		{
			for (int i = 0; i < constraints.Count; i++)
				SolveVelocity(storage, ref constraints[i]);
		}
	}

	// Solves the constraints of one manifold block. The world
	// dispatches a color batch of blocks across workers; because a color never
	// contains two manifolds that share a mutable body, blocks in one batch touch
	// disjoint body state, and the two points of a block stay on one thread.
	public void SolveVelocityBlockAt(BodyStorage storage, int blockIndex)
	{
		ConstraintBlock block = blocks[blockIndex];
		if (block.kind == .Joint)
		{
			// Relaxation is for contacts only.
			if (jointSolver != null && !relaxing)
				jointSolver.SolveVelocityRows(storage, block.start, block.count);
			return;
		}

		if (block.inverseDeterminant > 0.0f)
		{
			var first = ref constraints[block.start];
			var second = ref constraints[block.start + 1];
			SolveNormalPair(storage, ref first, ref second, block.normalCoupling, block.inverseDeterminant);
			SolveFriction(storage, ref first);
			SolveFriction(storage, ref second);
			return;
		}

		int end = block.start + block.count;
		for (int i = block.start; i < end; i++)
			SolveVelocity(storage, ref constraints[i]);
	}

	// Enumerate the two-row complementarity cases in feature order. An active
	// row reaches its target normal speed; an inactive row may separate freely.
	private void SolveNormalPair(BodyStorage storage, ref ContactConstraint first, ref ContactConstraint second,
		float coupling, float inverseDeterminant)
	{
		float k11 = 1.0f / first.normalMass;
		float k22 = 1.0f / second.normalMass;
		float v1 = Vector2D.Dot(RelativeVelocity(storage, first.indexA, first.indexB, first.anchorA, first.anchorB), first.normal);
		float v2 = Vector2D.Dot(RelativeVelocity(storage, second.indexA, second.indexB, second.anchorA, second.anchorB), second.normal);
		float b1 = v1 - first.restitutionBias - k11 * first.normalImpulse - coupling * second.normalImpulse;
		float b2 = v2 - second.restitutionBias - coupling * first.normalImpulse - k22 * second.normalImpulse;
		float next1 = (coupling * b2 - k22 * b1) * inverseDeterminant;
		float next2 = (coupling * b1 - k11 * b2) * inverseDeterminant;
		if (!(next1 >= 0.0f && next2 >= 0.0f))
		{
			next1 = -b1 * first.normalMass;
			next2 = 0.0f;
			if (!(next1 >= 0.0f && coupling * next1 + b2 >= 0.0f))
			{
				next1 = 0.0f;
				next2 = -b2 * second.normalMass;
				if (!(next2 >= 0.0f && coupling * next2 + b1 >= 0.0f))
				{
					if (!(b1 >= 0.0f && b2 >= 0.0f))
					{
						// Roundoff at a case boundary can reject every candidate.
						SolveNormal(storage, ref first);
						SolveNormal(storage, ref second);
						return;
					}
					next2 = 0.0f;
				}
			}
		}

		ApplyImpulse(storage, first, first.normal * (next1 - first.normalImpulse));
		ApplyImpulse(storage, second, second.normal * (next2 - second.normalImpulse));
		first.normalImpulse = next1;
		second.normalImpulse = next2;
	}

	// Integrates the post-solve velocities into the transforms. Sleeping and
	// static bodies are frozen; wake-on-touch already cleared the sleep flag of a
	// body that gained a contact this tick.
	public void IntegratePositions(BodyStorage storage, float deltaTime)
	{
		int count = storage.generations.Count;
		for (int i = 0; i < count; i++)
		{
			if (!storage.active[i])
				continue;
			if (storage.flags[i].HasFlag(.IsStatic) || storage.flags[i].HasFlag(.IsSleeping) || storage.flags[i].HasFlag(.OutOfWorld))
				continue;

			Vector2D position = storage.positions[i];
			position += storage.velocities[i] * deltaTime;
			storage.positions[i] = position;

			if (!storage.flags[i].HasFlag(.FreezeRotation))
			{
				float rotation = storage.rotations[i];
				rotation += storage.angularVelocities[i] * deltaTime;
				storage.RotateAboutCom(i, rotation);
			}
		}
	}

	// Non-linear Gauss-Seidel position solve. Each iteration removes a fraction of
	// the penetration that exceeds the linear slop, recomputed from the current
	// transforms so contacts in a stack converge together.
	public void SolvePositions(BodyStorage storage)
	{
		for (int iteration = 0; iteration < PhysicsSettings.PositionIterations; iteration++)
		{
			for (int i = 0; i < constraints.Count; i++)
				SolvePosition(storage, ref constraints[i]);
		}
	}

	// Position counterpart of SolveVelocityBlockAt(): one NGS pass over one
	// manifold block, safe to run concurrently with the other blocks of the batch.
	public void SolvePositionBlockAt(BodyStorage storage, int blockIndex)
	{
		ConstraintBlock block = blocks[blockIndex];
		if (block.kind == .Joint)
		{
			if (jointSolver != null)
				jointSolver.SolvePositionRows(storage, block.start, block.count);
			return;
		}

		// Soft contacts resolve overlap through their velocity bias.
		if (soft)
			return;

		float recovery = block.inverseDeterminant > 0.0f ? FacePositionRecovery : PositionRecovery;
		int end = block.start + block.count;
		for (int i = block.start; i < end; i++)
			SolvePosition(storage, ref constraints[i], recovery);
	}

	[Inline]
	private void SolvePosition(BodyStorage storage, ref ContactConstraint constraint, float recovery = PositionRecovery)
	{
		int indexA = constraint.indexA;
		int indexB = constraint.indexB;

		float invMassA = constraint.invMassA;
		float invMassB = constraint.invMassB;
		float invInertiaA = constraint.invInertiaA;
		float invInertiaB = constraint.invInertiaB;

		Vector2D positionA = storage.positions[indexA];
		Vector2D positionB = storage.positions[indexB];
		float rotationA = storage.rotations[indexA];
		float rotationB = storage.rotations[indexB];

		Vector2D anchorA = constraint.anchorA.Rotate(rotationA - constraint.startRotationA);
		Vector2D anchorB = constraint.anchorB.Rotate(rotationB - constraint.startRotationB);

		Vector2D displacement = (storage.Com(indexA) - constraint.startPositionA) - (storage.Com(indexB) - constraint.startPositionB)
			+ (anchorA - constraint.anchorA) - (anchorB - constraint.anchorB);

		float penetration = constraint.separation - Vector2D.Dot(displacement, constraint.normal) - PhysicsSettings.LinearSlop;
		if (penetration <= 0.0f)
			return;

		float rnA = Vector2D.Cross(anchorA, constraint.normal);
		float rnB = Vector2D.Cross(anchorB, constraint.normal);
		float normalK = invMassA + invMassB + invInertiaA * rnA * rnA + invInertiaB * rnB * rnB;
		if (normalK <= Epsilon)
			return;

		float correction = Math.Min(recovery * penetration, maxCorrection) / normalK;

		// Static bodies carry invMass == invInertia == 0 and therefore receive no
		// correction; skipping the store also keeps a static body shared by several
		// manifolds of one color batch read-only during the parallel solve.
		if (invMassA != 0.0f)
			storage.positions[indexA] = positionA + constraint.normal * (correction * invMassA);
		if (invInertiaA != 0.0f)
			storage.RotateAboutCom(indexA, rotationA + rnA * correction * invInertiaA);
		if (invMassB != 0.0f)
			storage.positions[indexB] = positionB - constraint.normal * (correction * invMassB);
		if (invInertiaB != 0.0f)
			storage.RotateAboutCom(indexB, rotationB - rnB * correction * invInertiaB);
	}

	[Inline]
	private void SolveVelocity(BodyStorage storage, ref ContactConstraint constraint)
	{
		SolveNormal(storage, ref constraint);
		SolveFriction(storage, ref constraint);
	}

	[Inline]
	private void SolveNormal(BodyStorage storage, ref ContactConstraint constraint)
	{
		int indexA = constraint.indexA;
		int indexB = constraint.indexB;

		// Normal impulse, clamped over the total accumulated impulse so a contact
		// can never pull the bodies together.
		Vector2D relativeVelocity = RelativeVelocity(storage, indexA, indexB, constraint.anchorA, constraint.anchorB);
		float normalVelocity = Vector2D.Dot(relativeVelocity, constraint.normal);
		float normalDelta = constraint.normalMass * (constraint.restitutionBias - normalVelocity);
		float oldNormalImpulse = constraint.normalImpulse;
		if (soft && !relaxing && constraint.separation >= 0.0f && constraint.restitutionBias <= 0.0f)
		{
			float overlap = Math.Max(0.0f, CurrentSeparation(storage, constraint) - PhysicsSettings.LinearSlop);
			float push = Math.Min(biasRate * overlap, maxCorrection / stepTime);
			normalDelta = constraint.normalMass * massScale * (push - normalVelocity) - impulseScale * oldNormalImpulse;
		}
		float newNormalImpulse = Math.Max(oldNormalImpulse + normalDelta, 0.0f);
		constraint.normalImpulse = newNormalImpulse;
		ApplyImpulse(storage, constraint, constraint.normal * (newNormalImpulse - oldNormalImpulse));
	}

	[Inline]
	private void SolveFriction(BodyStorage storage, ref ContactConstraint constraint)
	{
		int indexA = constraint.indexA;
		int indexB = constraint.indexB;
		// Coulomb friction, clamped by mu times the total accumulated normal
		// impulse solved above.
		Vector2D relativeVelocity = RelativeVelocity(storage, indexA, indexB, constraint.anchorA, constraint.anchorB);
		float tangentVelocity = Vector2D.Dot(relativeVelocity, constraint.tangent) + constraint.tangentSpeed;
		float tangentDelta = -constraint.tangentMass * tangentVelocity;
		float maxFriction = constraint.friction * constraint.normalImpulse;
		float oldTangentImpulse = constraint.tangentImpulse;
		float newTangentImpulse = Math.Clamp(oldTangentImpulse + tangentDelta, -maxFriction, maxFriction);
		constraint.tangentImpulse = newTangentImpulse;
		ApplyImpulse(storage, constraint, constraint.tangent * (newTangentImpulse - oldTangentImpulse));

		// Rolling resistance: a contact dissipates spin with a pure torque couple
		// bounded by the normal impulse, so a hard impact kills spin quickly while
		// a light resting contact only drags gently. The bound scales with the
		// body's angular drag, so drag 0 keeps the body free-spinning.
		if (constraint.rollingDrag > 0.0f && constraint.rollingRadius > 0.0f)
		{
			float invInertiaA = constraint.invInertiaA;
			float invInertiaB = constraint.invInertiaB;
			float rollingInverseK = invInertiaA + invInertiaB;
			if (rollingInverseK > Epsilon)
			{
				float relativeSpin = storage.angularVelocities[indexA] - storage.angularVelocities[indexB];
				float maxRolling = PhysicsSettings.RollingResistanceScale * constraint.rollingDrag
					* constraint.normalImpulse * constraint.rollingRadius;
				float targetRolling = constraint.rollingImpulse - relativeSpin / rollingInverseK;
				float newRollingImpulse = Math.Clamp(targetRolling, -maxRolling, maxRolling);
				float rollingDelta = newRollingImpulse - constraint.rollingImpulse;
				constraint.rollingImpulse = newRollingImpulse;
				if (invInertiaA != 0.0f)
					storage.angularVelocities[indexA] += rollingDelta * invInertiaA;
				if (invInertiaB != 0.0f)
					storage.angularVelocities[indexB] -= rollingDelta * invInertiaB;
			}
		}
	}

	[Inline]
	private static Vector2D RelativeVelocity(BodyStorage storage, int indexA, int indexB, Vector2D anchorA, Vector2D anchorB)
	{
		Vector2D velocityA = storage.velocities[indexA];
		Vector2D velocityB = storage.velocities[indexB];
		float angularA = storage.angularVelocities[indexA];
		float angularB = storage.angularVelocities[indexB];
		return (velocityA + Vector2D.Cross(angularA, anchorA)) - (velocityB + Vector2D.Cross(angularB, anchorB));
	}

	[Inline]
	private void ApplyImpulse(BodyStorage storage, ContactConstraint constraint, Vector2D impulse)
	{
		int indexA = constraint.indexA;
		int indexB = constraint.indexB;

		// A static body has zero inverse mass and inertia, so the impulse would be
		// a no-op store. Skipping it keeps statics read-only when several contact
		// manifolds of the same color batch share a floor or wall.
		float invMassA = constraint.invMassA;
		float invInertiaA = constraint.invInertiaA;
		if (invMassA != 0.0f)
			storage.velocities[indexA] += impulse * invMassA;
		if (invInertiaA != 0.0f)
			storage.angularVelocities[indexA] += Vector2D.Cross(constraint.anchorA, impulse) * invInertiaA;

		float invMassB = constraint.invMassB;
		float invInertiaB = constraint.invInertiaB;
		if (invMassB != 0.0f)
			storage.velocities[indexB] -= impulse * invMassB;
		if (invInertiaB != 0.0f)
			storage.angularVelocities[indexB] -= Vector2D.Cross(constraint.anchorB, impulse) * invInertiaB;
	}

	// Copies the accumulated impulses back into the manifolds so the world can
	// publish them to next tick's cache.
	public void PublishImpulses(List<ContactManifold> manifolds)
	{
		for (int i = 0; i < constraints.Count; i++)
		{
			ContactConstraint constraint = constraints[i];
			if (constraint.manifoldIndex < 0 || constraint.manifoldIndex >= manifolds.Count)
				continue;

			var manifold = ref manifolds[constraint.manifoldIndex];
			if (constraint.pointIndex < 0 || constraint.pointIndex >= manifold.pointCount)
				continue;

			manifold.points[constraint.pointIndex].normalImpulse = constraint.normalImpulse;
			manifold.points[constraint.pointIndex].tangentImpulse = constraint.tangentImpulse;
		}
	}

	public int GetBufferCapacity()
	{
		return constraints.Capacity + blocks.Capacity;
	}

	public static void ResolveWorldBounds(BodyStorage storage, BodyId bodyId, AABB bounds,
		int iterations = PhysicsSettings.VelocityIterations, float restitutionThreshold = 0.25f)
	{
		int index;
		if (!storage.TryGetIndex(bodyId, out index))
			return;

		if (storage.flags[index].HasFlag(.IsStatic) || storage.motions[index] == .Kinematic)
			return;

		if (storage.colliderTypes[index] == .None)
			return;

		// First pull the whole AABB inside so nothing can escape the bounds.
		AABB aabb = storage.ComputeAABB(index);
		Vector2D position = storage.positions[index];
		if (aabb.min.x < bounds.min.x)
			position.x += bounds.min.x - aabb.min.x;
		else if (aabb.max.x > bounds.max.x)
			position.x -= aabb.max.x - bounds.max.x;
		if (aabb.min.y < bounds.min.y)
			position.y += bounds.min.y - aabb.min.y;
		else if (aabb.max.y > bounds.max.y)
			position.y -= aabb.max.y - bounds.max.y;
		storage.positions[index] = position;
		aabb = storage.ComputeAABB(index);

		// Then resolve real contacts at the shape's support points on every touched
		// edge. They are solved together with accumulated impulses (rather than one
		// impulse per point) so a flat face shares the load across two contacts and
		// rests, while a tilted body reports only its lowest corner and is torqued
		// flat over the following ticks.
		Vector2D[2] support = .();
		Span<Vector2D> supportSpan = .(&support[0], 2);
		// shortcut: 32 contacts cover 4 edges of 4 touching colliders; later ones are dropped.
		BoundaryContact[32] contacts = .();
		Span<BoundaryContact> contactSpan = .(&contacts[0], contacts.Count);
		int contactCount = 0;
		float touchSlop = PhysicsSettings.LinearSlop;

		if (aabb.min.x <= bounds.min.x + touchSlop)
			contactCount = CollectBoundaryContacts(storage, index, .(-1.0f, 0.0f), .(1.0f, 0.0f), 0, bounds.min.x, supportSpan, contactSpan, contactCount, restitutionThreshold);
		if (aabb.max.x >= bounds.max.x - touchSlop)
			contactCount = CollectBoundaryContacts(storage, index, .(1.0f, 0.0f), .(-1.0f, 0.0f), 0, bounds.max.x, supportSpan, contactSpan, contactCount, restitutionThreshold);
		if (aabb.min.y <= bounds.min.y + touchSlop)
			contactCount = CollectBoundaryContacts(storage, index, .(0.0f, -1.0f), .(0.0f, 1.0f), 1, bounds.min.y, supportSpan, contactSpan, contactCount, restitutionThreshold);
		if (aabb.max.y >= bounds.max.y - touchSlop)
			contactCount = CollectBoundaryContacts(storage, index, .(0.0f, 1.0f), .(0.0f, -1.0f), 1, bounds.max.y, supportSpan, contactSpan, contactCount, restitutionThreshold);

		if (contactCount > 0)
			SolveBoundaryContacts(storage, index, contactSpan, contactCount, iterations);
	}

	// One world-bound contact: a support point projected onto the edge the body
	// crossed, plus the accumulated impulses the multi-point solve settles.
	private struct BoundaryContact
	{
		public Vector2D point;
		public Vector2D normal;
		public float normalMass;
		public float tangentMass;
		public float normalImpulse;
		public float tangentImpulse;
		public float restitutionBias;
	}

	private static int CollectBoundaryContacts(BodyStorage storage, int index, Vector2D outward, Vector2D inward, int axis, float boundary, Span<Vector2D> support, Span<BoundaryContact> contacts, int count, float restitutionThreshold)
	{
		int written = count;
		Vector2D position = storage.Com(index);
		Vector2D velocity = storage.velocities[index];
		float angularVelocity = storage.angularVelocities[index];
		float invMass = storage.invMasses[index];
		float invInertia = storage.invInertias[index];
		float restitution = storage.GetRestitution(index);
		Vector2D tangentDirection = inward.Perp;

		// Every collider of the body, not just the first: a compound can rest on any of them.
		ShapeStorage shapes = storage.shapes;
		for (int shapeIndex = shapes.GetFirstShapeIndex(index); shapeIndex >= 0; shapeIndex = shapes.GetNextShapeIndex(shapeIndex))
		{
			int supportCount = CollisionDetector.CollectSupportPoints(storage, index, shapeIndex, outward, support);
			for (int i = 0; i < supportCount && written < contacts.Length; i++)
			{
				Vector2D point = support[i];
				float outside = axis == 0
					? (outward.x < 0.0f ? boundary - point.x : point.x - boundary)
					: (outward.y < 0.0f ? boundary - point.y : point.y - boundary);
				if (outside < -PhysicsSettings.LinearSlop)
					continue;

				Vector2D contactPoint = axis == 0 ? .(boundary, point.y) : .(point.x, boundary);
				Vector2D r = contactPoint - position;
				float rCrossN = Vector2D.Cross(r, inward);
				float normalK = invMass + rCrossN * rCrossN * invInertia;
				if (normalK <= Epsilon)
					continue;
				float rCrossT = Vector2D.Cross(r, tangentDirection);
				float tangentK = invMass + rCrossT * rCrossT * invInertia;

				Vector2D contactVelocity = velocity + Vector2D.Cross(angularVelocity, r);
				float approachSpeed = Vector2D.Dot(contactVelocity, inward);

				BoundaryContact contact = .();
				contact.point = contactPoint;
				contact.normal = inward;
				contact.normalMass = 1.0f / normalK;
				contact.tangentMass = tangentK > Epsilon ? 1.0f / tangentK : 0.0f;
				contact.restitutionBias = approachSpeed < -restitutionThreshold ? -restitution * approachSpeed : 0.0f;
				contacts[written++] = contact;
			}
		}
		return written;
	}

	private static void SolveBoundaryContacts(BodyStorage storage, int index, Span<BoundaryContact> contacts, int count, int iterations)
	{
		Vector2D position = storage.Com(index);
		Vector2D velocity = storage.velocities[index];
		float angularVelocity = storage.angularVelocities[index];
		float invMass = storage.invMasses[index];
		float invInertia = storage.invInertias[index];
		float friction = storage.GetFriction(index);

		for (int iteration = 0; iteration < iterations; iteration++)
		{
			for (int i = 0; i < count; i++)
			{
				var contact = ref contacts[i];
				Vector2D r = contact.point - position;
				Vector2D contactVelocity = velocity + Vector2D.Cross(angularVelocity, r);

				float normalVelocity = Vector2D.Dot(contactVelocity, contact.normal);
				float normalDelta = contact.normalMass * (contact.restitutionBias - normalVelocity);
				float oldNormal = contact.normalImpulse;
				float newNormal = Math.Max(oldNormal + normalDelta, 0.0f);
				contact.normalImpulse = newNormal;
				Vector2D normalImpulse = contact.normal * (newNormal - oldNormal);
				velocity += normalImpulse * invMass;
				angularVelocity += Vector2D.Cross(r, normalImpulse) * invInertia;

				contactVelocity = velocity + Vector2D.Cross(angularVelocity, r);
				Vector2D tangent = contact.normal.Perp;
				float tangentVelocity = Vector2D.Dot(contactVelocity, tangent);
				float tangentDelta = -contact.tangentMass * tangentVelocity;
				float maxFriction = friction * newNormal;
				float oldTangent = contact.tangentImpulse;
				float newTangent = Math.Clamp(oldTangent + tangentDelta, -maxFriction, maxFriction);
				contact.tangentImpulse = newTangent;
				Vector2D tangentImpulse = tangent * (newTangent - oldTangent);
				velocity += tangentImpulse * invMass;
				angularVelocity += Vector2D.Cross(r, tangentImpulse) * invInertia;
			}
		}

		// Contact spin damping: a body pressed against a bound loses spin in
		// proportion to its accumulated normal impulse, like rolling resistance, so
		// a box or capsule sliding along a screen edge comes to rest instead of
		// spinning forever.
		float angularDamping = storage.angularDampings[index];
		for (int i = 0; i < count; i++)
		{
			BoundaryContact contact = contacts[i];
			if (contact.normalImpulse <= 0.0f || invInertia <= 0.0f)
				continue;
			Vector2D r = contact.point - position;
			float maxRolling = PhysicsSettings.RollingResistanceScale * angularDamping * contact.normalImpulse * r.Length;
			if (maxRolling <= 0.0f)
				continue;
			float spinDelta = Math.Clamp(-angularVelocity / invInertia, -maxRolling, maxRolling);
			angularVelocity += spinDelta * invInertia;
		}

		storage.velocities[index] = velocity;
		storage.angularVelocities[index] = angularVelocity;
	}
}

using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D;

// Shared impact times along the planned trajectories, after the position solver.
// Free dynamic bodies sweep automatically against fixed and kinematic shapes.
// Dynamic pairs require a bullet. The Tallow policy restricts automatic CCD to
// fixed geometry and requires exactly one dynamic bullet for all other pairs.
// Prescribed bodies also sweep for sensor transits. Their poses remain
// authoritative, and only free dynamics receive impact impulses.
extension PhysicsWorld
{
	// Work is bounded per part cast and per tick. The tick budget also bounds
	// unresolved casts and zero-progress contacts that require a safe stop.
	private const int MaxToiIterations = 32;
	public const int MaxCcdImpactsPerTick = 8;

	private struct CcdBody
	{
		public Vector2D start;
		public float startRotation;
		public BodyTransform end;
		public ConvexSweepMotion motion;
		public AABB swept;
		public float angularTravel;
		public bool unbounded;
		public bool frozen;
		public bool pendingStop;
		public bool redirected;
		public bool jointed;
		public bool settled;
		public int stamp;
	}

	private struct CcdHit
	{
		public double time;
		public PairState pair;
		public int shapeA;
		public int shapeB;
		public int partA;
		public int partB;
		public bool confirmed;
		public bool angular;
		public ContactModification material;
	}

	private List<CcdBody> ccdBodies = new .() ~ delete _;
	private int ccdStamp;
	private List<int> ccdCandidates = new .() ~ delete _;
	private List<int> ccdTileCandidates = new .() ~ delete _;
	private ImpulseSolver ccdSolver = new .() ~ delete _;
	private CcdHit ccdHit;
	private int ccdImpacts;
	private int ccdUnresolved;
	private bool ccdExhausted;
	private double ccdFirstImpactFraction;

	// Diagnostics for the last completed Step, including safe stops with no impulse.
	public void GetCcdDiagnostics(out int impacts, out int unresolved, out bool exhausted, out double firstImpactFraction)
	{
		using (syncMonitor.Enter())
		{
			impacts = ccdImpacts;
			unresolved = ccdUnresolved;
			exhausted = ccdExhausted;
			firstImpactFraction = ccdFirstImpactFraction;
		}
	}

	// Rapier-style (Tallow) CCD rules, see the top of this file. Off by default.
	// Saved by SaveState.
	public bool fixedOnlyAutomaticCcd;

	// Behaviour change, on by default (hashed in the config fingerprint). Residual passes after an impact skip free movers whose first
	// pass found no hit and no swept sensor, and that no impact has redirected since: their path is
	// only a sub-segment of one already cleared against every target. Not saved; set it identically
	// on both sides of a rollback.
	public bool ccdSkipSettledMovers = true;

	public bool SetContinuous(BodyId id, bool continuous)
	{
		using (syncMonitor.Enter())
		{
			if (!storage.IsValid(id))
				return CheckBodySetting(false, id);
			int i = (int)id.index;
			storage.flags[i] = continuous ? (storage.flags[i] | .Continuous) : (BodyFlags)((uint8)storage.flags[i] & ~(uint8)BodyFlags.Continuous);
			return true;
		}
	}

	// False for a stale handle.
	public bool IsContinuous(BodyId id)
	{
		using (syncMonitor.Enter())
			return storage.IsValid(id) && storage.flags[(int)id.index].HasFlag(.Continuous);
	}

	// Poses before position integration; contacts were detected on these.
	private void CaptureContinuousStart()
	{
		ccdBodies.Resize(storage.generations.Count);
		ccdStamp++;
		for (int i in storage.MovingSlots)
		{
			CcdBody body = default;
			body.start = storage.positions[i];
			body.startRotation = storage.rotations[i];
			ccdBodies[i] = body;
		}
	}

	// Static targets are filled on first use in a tick, so untouched ones cost nothing.
	private void PrepareStaticCcdBody(int index)
	{
		if (!storage.flags[index].HasFlag(.IsStatic) || ccdBodies[index].stamp == ccdStamp)
			return;
		CcdBody body = default;
		body.stamp = ccdStamp;
		body.start = storage.positions[index];
		body.startRotation = storage.rotations[index];
		body.end = .(body.start, body.startRotation);
		body.motion = .(.Zero, body.start, .Zero, body.startRotation, 0.0f);
		body.swept = storage.bodyAABBs[index];
		ccdBodies[index] = body;
	}

	private bool IsCcdMover(int index)
	{
		return storage.active[index] && storage.motions[index] == .Dynamic && !storage.hasTargets[index]
			&& !storage.flags[index].HasFlag(.IsStatic) && !storage.flags[index].HasFlag(.OutOfWorld)
			&& storage.colliderTypes[index] != .None;
	}

	private void SolveContinuous(float deltaTime, SolverSettings settings)
	{
		ccdImpacts = 0;
		ccdUnresolved = 0;
		ccdExhausted = false;
		ccdFirstImpactFraction = 1.0;
		for (int i in storage.MovingSlots)
			ccdBodies[i].end = .(storage.positions[i], storage.rotations[i]);
		MarkCcdJointedBodies();

		bool treeSynced = true; // The broadphase synced the tree this step.
		double elapsed = 0.0;
		double remainingFraction = 1.0;
		int passes = 0;
		while (true)
		{
			int firstSensor = sweptSensors.Count;
			ccdHit = .();
			ccdHit.time = 1.0;
			FindContinuousHits(passes != 0, false, ref treeSynced);
			if (ccdHit.time >= 1.0)
				break;

			int witness = NoteCcdWitness(elapsed + remainingFraction * ccdHit.time, passes == MaxCcdImpactsPerTick);
			if (passes == MaxCcdImpactsPerTick)
			{
				ccdExhausted = true;
				StopCcdAtBudget(firstSensor, ref treeSynced);
				break;
			}

			KeepSweptSensorPrefix(firstSensor, ccdHit.time);
			AdvanceCcdPaths(ccdHit.time);
			float duration = (float)(remainingFraction * deltaTime);
			elapsed += remainingFraction * ccdHit.time;
			remainingFraction *= 1.0 - ccdHit.time;
			int impacts = ccdImpacts;
			ResolveCcdHit(duration, (float)(remainingFraction * deltaTime), settings.restitutionThreshold);
			if (ccdImpacts != impacts)
			{
				if (impacts == 0)
					ccdFirstImpactFraction = elapsed;
				if (witness >= 0)
					ccdWitnesses[witness].appliedImpact = true;
			}
			passes++;
		}

		for (int i in storage.MovingSlots)
		{
			if (!IsCcdMover(i))
				continue;
			BodyTransform end = ccdBodies[i].end;
			storage.positions[i] = end.position;
			storage.rotations[i] = end.rotation;
			CheckCoordinateLimit(storage, i, maxCoordinate);
		}
		EmitSweptSensors();
	}

	private void MarkCcdJointedBodies()
	{
		for (JointMeta meta in joints.metas)
		{
			if (!meta.active || !meta.flags.HasFlag(.Enabled))
				continue;
			if (storage.TryGetIndex(meta.bodyA, let indexA) && storage.motions[indexA] == .Dynamic)
				ccdBodies[indexA].jointed = true;
			if (storage.TryGetIndex(meta.bodyB, let indexB) && storage.motions[indexB] == .Dynamic)
				ccdBodies[indexB].jointed = true;
		}
	}

	private void StopCcdAtBudget(int firstSensor, ref bool treeSynced)
	{
		// A held path can create new encounters, so check the resulting
		// trajectories again before allowing other bodies to finish the tick.
		for (int pass < MaxCcdImpactsPerTick)
		{
			KeepSweptSensorPrefix(firstSensor, -1.0);
			for (int i in storage.MovingSlots)
			{
				if (ccdBodies[i].pendingStop && IsCcdMover(i))
					FreezeCcdBody(i);
			}
			ccdHit.time = 1.0;
			FindContinuousHits(true, false, ref treeSynced);
			if (ccdHit.time >= 1.0)
				return;
		}

		KeepSweptSensorPrefix(firstSensor, -1.0);
		for (int i in storage.MovingSlots)
		{
			if (IsCcdMover(i))
				FreezeCcdBody(i);
		}
		FindContinuousHits(true, true, ref treeSynced);
	}

	private void AdvanceCcdPaths(double time)
	{
		if (time == 0.0)
			return;
		for (int i in storage.MovingSlots)
		{
			var body = ref ccdBodies[i];
			if (!storage.active[i] || storage.flags[i].HasFlag(.OutOfWorld) || storage.colliderTypes[i] == .None)
				continue;
			BodyTransform pose = SweepPose(body.motion, time);
			body.start = pose.position;
			body.startRotation = pose.rotation;
		}
	}

	private void FreezeCcdBody(int index)
	{
		var body = ref ccdBodies[index];
		body.end = .(body.start, body.startRotation);
		body.frozen = true;
		body.redirected = true;
	}

	private void FindContinuousHits(bool residual, bool sensorsOnly, ref bool treeSynced)
	{
		float maxKinematicMove = 0.0f;
		float maxDynamicMove = 0.0f;
		bool anyContinuous = false;
		for (int i in storage.MovingSlots)
		{
			if (!storage.active[i] || storage.flags[i].HasFlag(.OutOfWorld) || storage.colliderTypes[i] == .None)
				continue;

			var body = ref ccdBodies[i];
			body.pendingStop = false;
			Vector2D pivot = storage.MotionLocalPivot(i);
			Vector2D startOffset = pivot == .Zero ? .Zero : pivot.Rotate(body.startRotation);
			Vector2D endOffset = pivot == .Zero ? .Zero : pivot.Rotate(body.end.rotation);
			body.motion = .(pivot, body.start + startOffset, (body.end.position - body.start) + (endOffset - startOffset),
				body.startRotation, body.end.rotation - body.startRotation);
			AABB original = storage.bodyAABBs[i];
			AABB bounds = original;
			if (residual && !storage.flags[i].HasFlag(.IsStatic) && !storage.IsSleeping(i))
			{
				Vector2D position = storage.positions[i];
				float rotation = storage.rotations[i];
				storage.positions[i] = body.start;
				storage.rotations[i] = body.startRotation;
				bounds = storage.ComputeAABB(i);
				storage.positions[i] = position;
				storage.rotations[i] = rotation;
			}

			Vector2D travel = body.motion.move;
			body.swept = bounds.Combined(.(bounds.min + travel, bounds.max + travel));
			body.angularTravel = 0.0f;
			body.unbounded = false;
			if (body.motion.turn != 0.0f)
			{
				AABB linear = body.swept;
				BuildAngularBounds(i, ref body);
				AABB reachable = linear.Expanded(body.angularTravel + TouchTolerance);
				body.swept = .(Vector2D.Max(body.swept.min, reachable.min), Vector2D.Min(body.swept.max, reachable.max));
			}

			anyContinuous |= storage.flags[i].HasFlag(.Continuous);
			float reach = body.unbounded ? float.MaxValue : travel.Length + body.angularTravel;
			if (residual && !body.unbounded)
			{
				// The tree still indexes tick-start boxes.
				reach += Math.Max((bounds.min - original.min).Length, (bounds.max - original.max).Length);
			}
			if (storage.motions[i] == .Kinematic)
				maxKinematicMove = Math.Max(maxKinematicMove, reach);
			else if (storage.motions[i] == .Dynamic)
				maxDynamicMove = Math.Max(maxDynamicMove, reach);
		}

		float reach = Math.Max(maxKinematicMove, anyContinuous ? maxDynamicMove : 0.0f);
		for (int i in storage.MovingSlots)
		{
			bool freeMover = IsCcdMover(i);
			if (!freeMover && (!storage.active[i] || !storage.hasTargets[i]
				|| storage.flags[i].HasFlag(.OutOfWorld) || storage.colliderTypes[i] == .None))
				continue;

			var body = ref ccdBodies[i];
			if (residual && body.settled && !body.redirected && !body.frozen)
				continue;
			float travel = body.motion.move.Length + body.angularTravel;
			if (!body.unbounded && travel + reach <= (residual ? 0.0f : PhysicsSettings.LinearSlop * 0.5f))
				continue;

			if (freeMover && !residual)
			{
				float halfWidth = float.MaxValue;
				ConvexProxy proxy = default;
				for (int shape = shapes.GetFirstShapeIndex(i); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
					halfWidth = Math.Min(halfWidth, HalfWidth(shape, ref proxy));
				if (!body.unbounded && travel + reach <= halfWidth * 0.5f)
				{
					body.settled = ccdSkipSettledMovers;
					continue;
				}
			}

			if (!treeSynced)
			{
				treeBroadphase.Sync(storage);
				treeSynced = true;
			}

			AABB swept = body.unbounded ? .(.(float.MinValue, float.MinValue), .(float.MaxValue, float.MaxValue))
				: body.swept.Expanded(reach + TouchTolerance);
			int sensorMark = sweptSensors.Count;
			treeBroadphase.QueryAABB(swept, ccdCandidates);
			for (int other in ccdCandidates)
				SweepBodyPair(i, other, freeMover, sensorsOnly);
			if (!residual && freeMover && ccdSkipSettledMovers)
				body.settled = !body.pendingStop && !body.unbounded && sweptSensors.Count == sensorMark;
		}
	}

	private void SweepBodyPair(int indexA, int indexB, bool freeA, bool sensorsOnly)
	{
		if (indexA == indexB || storage.flags[indexB].HasFlag(.OutOfWorld))
			return;

		// A free mover owns the sweep against a target. Between two targets,
		// visit the sensor pair once in slot order.
		if (!freeA && (IsCcdMover(indexB) || (storage.hasTargets[indexB] && indexB < indexA)))
			return;

		bool dynamicA = storage.motions[indexA] == .Dynamic;
		bool dynamicB = storage.motions[indexB] == .Dynamic && !storage.flags[indexB].HasFlag(.IsStatic);
		bool bulletA = dynamicA && storage.flags[indexA].HasFlag(.Continuous);
		bool bulletB = dynamicB && storage.flags[indexB].HasFlag(.Continuous);
		if (fixedOnlyAutomaticCcd)
		{
			if (!storage.flags[indexB].HasFlag(.IsStatic) && bulletA == bulletB)
				return;
		}
		else if (dynamicA && dynamicB && !bulletA && !bulletB)
			return;
		if (joints.SuppressesContact(indexA, indexB))
			return;

		PrepareStaticCcdBody(indexB);
		CcdBody a = ccdBodies[indexA];
		CcdBody b = ccdBodies[indexB];
		// Sub-slop turns are handled by the established translation allowance.
		bool angular = a.angularTravel + b.angularTravel > PhysicsSettings.LinearSlop || a.unbounded || b.unbounded;
		if (!a.unbounded && !b.unbounded && !a.swept.Expanded(TouchTolerance).Overlaps(b.swept))
			return;
		bool redirected = a.redirected || b.redirected;
		float linearTravel = (a.motion.move - b.motion.move).Length;
		float travel = linearTravel + a.angularTravel + b.angularTravel;
		// A jointed limb already touching fixed geometry whose centre cannot reach the
		// target's mid-plane this tick stays with the discrete solver, which pushes it
		// back out the same side. Stopping it tears joints and spends the impact budget.
		bool jointedRest = a.jointed && !dynamicB && !bulletA && !redirected;

		ConvexProxy extent = default;
		for (int shapeA = shapes.GetFirstShapeIndex(indexA); shapeA >= 0; shapeA = shapes.GetNextShapeIndex(shapeA))
		{
			float halfWidthA = HalfWidth(shapeA, ref extent);

			for (int shapeB = shapes.GetFirstShapeIndex(indexB); shapeB >= 0; shapeB = shapes.GetNextShapeIndex(shapeB))
			{
				if (!shapes.metas[shapeA].filter.Normalized.ShouldCollide(shapes.metas[shapeB].filter.Normalized))
					continue;

				bool sensor = shapes.metas[shapeA].isSensor || shapes.metas[shapeB].isSensor;
				if (!sensor && (!freeA || sensorsOnly || (a.frozen && (!IsCcdMover(indexB) || b.frozen))))
					continue;

				float thinnest = dynamicB || !freeA ? Math.Min(halfWidthA, HalfWidth(shapeB, ref extent)) : halfWidthA;
				if (!a.unbounded && !b.unbounded && travel <= (redirected ? 0.0f : thinnest * 0.5f))
					continue;

				if (sensor && !angular)
				{
					SweepSensorPair(indexA, shapeA, indexB, shapeB, freeA ? halfWidthA : thinnest);
					continue;
				}

				PairState pair = MakePair(indexA, shapeA, indexB, shapeB, sensor);
				double sensorTime = 1.0;
				for (int partA = 0; partA < PartCount(shapeA); partA++)
				{
					for (int partB = 0; partB < PartCount(shapeB); partB++)
					{
						double time;
						bool confirmed = true;
						ContactModification material = .();
						if (angular)
						{
							if (!AngularTimeOfImpact(indexA, shapeA, partA, indexB, shapeB, partB,
									sensor, redirected || linearTravel > thinnest * 0.5f, halfWidthA, out time, out confirmed, out material))
								continue;
						}
						else
						{
							float linearTime;
							if (!TimeOfImpact(shapeA, partA, a, shapeB, partB, b, halfWidthA, false, out linearTime, out confirmed)
								|| !SweepStops(indexA, shapeA, partA, indexB, shapeB, partB, linearTime, out material))
								continue;
							time = linearTime;
						}

						if (sensor)
						{
							sensorTime = Math.Min(sensorTime, time);
							continue;
						}

						if (jointedRest && confirmed && time == 0.0 && travel <= halfWidthA + Math.Min(halfWidthA, HalfWidth(shapeB, ref extent)))
							continue;

						if (confirmed && solverTunables.internalEdgeRemoval
							&& !CcdPassesInternalEdges(indexA, indexB, shapeA, partA, shapeB, partB, time))
							continue;

						KeepCcdHit(time, pair, indexA < indexB, shapeA, shapeB, partA, partB, confirmed, angular, material);
					}
				}
				if (sensorTime < 1.0 && !SweepShapesOverlap(shapeA, a.start, a.startRotation, shapeB, b.start, b.startRotation))
					NoteSweptSensor(pair, shapeA, shapeB, sensorTime);
			}
		}
	}

	private void KeepCcdHit(double time, PairState pair, bool ordered, int shapeA, int shapeB, int partA, int partB, bool confirmed, bool angular, ContactModification material)
	{
		ccdBodies[(int)pair.slotA].pendingStop = true;
		ccdBodies[(int)pair.slotB].pendingStop = true;
		int firstPart = ordered ? partA : partB;
		int secondPart = ordered ? partB : partA;
		if (!ConvexSweep.Precedes(time, pair, firstPart, secondPart, ccdHit.time, ccdHit.pair, ccdHit.partA, ccdHit.partB))
			return;
		ccdHit = .()
		{
			time = time,
			pair = pair,
			shapeA = ordered ? shapeA : shapeB,
			shapeB = ordered ? shapeB : shapeA,
			partA = firstPart,
			partB = secondPart,
			confirmed = confirmed,
			angular = angular,
			material = material
		};
	}

	// Smallest half-thickness, never below LinearSlop.
	private float HalfWidth(int shapeIndex, ref ConvexProxy proxy)
	{
		Vector2D front;
		BuildShapeProxyAt(shapeIndex, 0, .Zero, 0.0f, ref proxy, out front);

		float inner = 0.0f;
		if (proxy.count > 2)
		{
			Vector2D centre = Centroid(proxy);
			inner = float.MaxValue;
			for (int i = 0; i < proxy.count; i++)
			{
				Vector2D edge = proxy.points[(i + 1) % proxy.count] - proxy.points[i];
				inner = Math.Min(inner, Math.Abs(Vector2D.Cross(edge.Normalized, centre - proxy.points[i])));
			}
		}
		return Math.Max(inner + proxy.radius, PhysicsSettings.LinearSlop);
	}

	private static Vector2D Centroid(ConvexProxy proxy)
	{
		Vector2D sum = .Zero;
		for (int i < proxy.count)
			sum += proxy.points[i];
		return proxy.count > 0 ? sum / proxy.count : .Zero;
	}

	private bool TimeOfImpact(int shapeA, int partA, CcdBody a, int shapeB, int partB, CcdBody b,
		float halfWidth, bool sensor, out float time, out bool confirmed)
	{
		time = 0.0f;
		confirmed = true;
		int evaluations = 0;
		bool iterationLimit = false;
		defer { NoteToiWork(evaluations, iterationLimit); }
		Vector2D relative = a.motion.move - b.motion.move;
		ConvexProxy proxyA = default;
		ConvexProxy proxyB = default;
		Vector2D frontA, frontB;
		BuildShapeProxyAt(shapeA, partA, .Zero, a.startRotation, ref proxyA, out frontA);
		BuildShapeProxyAt(shapeB, partB, b.start - a.start, b.startRotation, ref proxyB, out frontB);
		// One-sided geometry lets motion from behind through.
		if ((frontB != .Zero && Vector2D.Dot(relative, frontB) >= 0.0f)
			|| (frontA != .Zero && Vector2D.Dot(relative, frontA) <= 0.0f))
			return false;

		ProxyDistance contact = ConvexDistance.Compute(&proxyA, .Zero, &proxyB);
		evaluations++;
		float allowance = Math.Min(PhysicsSettings.LinearSlop * 2.0f, halfWidth * 0.25f);
		// A grazing sensor can overlap without reaching the solid penetration
		// allowance. Require a shallow overlap beyond the cast's tolerance.
		float target = sensor ? -2.0f * TouchTolerance : -allowance;
		if (contact.distance <= 0.0f)
		{
			// An existing overlap gets an impact only for renewed approach.
			// Its penetration correction belongs to the discrete phase.
			// Slow contacts are already handled by the discrete solver. A fast
			// glancing path still needs the normal response before the next seam.
			float normalTravel = -Vector2D.Dot(relative, contact.normal);
			float tangentTravel = Math.Abs(Vector2D.Cross(relative, contact.normal));
			bool glancing = tangentTravel > Math.Max(2.0f * halfWidth, 4.0f * normalTravel);
			float approach = (glancing || a.redirected || b.redirected) ? TouchTolerance : Math.Min(allowance, PhysicsSettings.LinearSlop);
			return !sensor && normalTravel > approach
				&& CcdHitsFront(contact.normal, frontA, frontB);
		}

		float t = 0.0f;
		int iteration = 0;
		for (; iteration < MaxToiIterations; iteration++)
		{
			float closing = -Vector2D.Dot(relative, contact.normal);
			if (!(Math.Abs(contact.distance) < float.MaxValue && Math.Abs(closing) < float.MaxValue))
				break;
			if (closing <= 0.0f)
				return false;
			if (contact.distance <= target + TouchTolerance)
			{
				time = t;
				return CcdHitsFront(contact.normal, frontA, frontB);
			}
			if (contact.distance > 0.0f)
				time = t;
			float next = t + (contact.distance - target) / closing;
			if (next >= 1.0f)
				return false;
			if (!(next > t))
				break;
			t = next;
			contact = ConvexDistance.Compute(&proxyA, relative * t, &proxyB);
			evaluations++;
		}
		iterationLimit = iteration == MaxToiIterations;
		confirmed = false;
		return !sensor;
	}

	private static bool CcdHitsFront(Vector2D normal, Vector2D frontA, Vector2D frontB)
		=> (frontA == .Zero || Vector2D.Dot(normal, frontA) < 0.0f)
			&& (frontB == .Zero || Vector2D.Dot(normal, frontB) > 0.0f);
}

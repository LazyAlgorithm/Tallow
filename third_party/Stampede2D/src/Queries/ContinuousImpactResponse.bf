using System;
using Stampede2D.Bodies;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

extension PhysicsWorld
{
	private void ResolveCcdHit(float duration, float remaining, float restitutionThreshold)
	{
		int indexA = (int)ccdHit.pair.slotA;
		int indexB = (int)ccdHit.pair.slotB;
		if (!ccdHit.confirmed || !(duration > 0.0f))
		{
			StopUnresolvedCcdPair(indexA, indexB);
			return;
		}

		for (int index in int[2](indexA, indexB))
		{
			if (IsCcdMover(index) && storage.IsSleeping(index))
				storage.WakeBody(index);
		}
		bool freeA = IsCcdMover(indexA) && !ccdBodies[indexA].frozen;
		bool freeB = IsCcdMover(indexB) && !ccdBodies[indexB].frozen;
		BodyTransform poseA = .(storage.positions[indexA], storage.rotations[indexA]);
		BodyTransform poseB = .(storage.positions[indexB], storage.rotations[indexB]);
		Vector2D velocityA = storage.velocities[indexA];
		Vector2D velocityB = storage.velocities[indexB];
		float spinA = storage.angularVelocities[indexA];
		float spinB = storage.angularVelocities[indexB];
		SetCcdContactPose(indexA, freeA, duration);
		SetCcdContactPose(indexB, freeB, duration);

		ContactManifold manifold;
		bool valid = RefreshCcdManifold(indexA, indexB, ccdHit.shapeA, ccdHit.partA, ccdHit.shapeB, ccdHit.partB, ccdHit.time, out manifold);
		if (valid && solverTunables.internalEdgeRemoval)
			valid = RemoveInternalEdge(ref manifold, true);
		if (valid)
		{
			manifold.friction = Math.Max(ccdHit.material.friction, 0.0f);
			manifold.restitution = Math.Max(ccdHit.material.restitution, 0.0f);
			manifold.tangentSpeed = ccdHit.material.tangentSpeed;
			valid = IsFinite(manifold.friction) && IsFinite(manifold.restitution) && IsFinite(manifold.tangentSpeed)
				&& IsFinite(manifold.normal) && IsFinite(manifold.points[0].position);
			if (valid)
			{
				ccdSolver.[Friend]SolveImpact(storage, manifold, restitutionThreshold, freeA ? -1 : indexA, freeB ? -1 : indexB);
				valid = IsFinite(storage.velocities[indexA]) && IsFinite(storage.velocities[indexB])
					&& IsFinite(storage.angularVelocities[indexA]) && IsFinite(storage.angularVelocities[indexB]);
			}
		}

		storage.positions[indexA] = poseA.position;
		storage.rotations[indexA] = poseA.rotation;
		storage.positions[indexB] = poseB.position;
		storage.rotations[indexB] = poseB.rotation;
		if (!freeA || !valid)
		{
			storage.velocities[indexA] = velocityA;
			storage.angularVelocities[indexA] = spinA;
		}
		if (!freeB || !valid)
		{
			storage.velocities[indexB] = velocityB;
			storage.angularVelocities[indexB] = spinB;
		}

		if (valid && ((freeA && (storage.velocities[indexA] != velocityA || storage.angularVelocities[indexA] != spinA))
			|| (freeB && (storage.velocities[indexB] != velocityB || storage.angularVelocities[indexB] != spinB))))
		{
			ccdImpacts++;
			if (ccdHit.angular || (freeA && storage.angularVelocities[indexA] != spinA)
				|| (freeB && storage.angularVelocities[indexB] != spinB))
				ClearAngularImpact(indexA, indexB, freeA, freeB, manifold);
			if (freeA)
				UpdateCcdRemainder(indexA, remaining);
			if (freeB)
				UpdateCcdRemainder(indexB, remaining);
		}
		else
			StopUnresolvedCcdPair(indexA, indexB);
	}

	private void ClearAngularImpact(int indexA, int indexB, bool freeA, bool freeB, ContactManifold manifold)
	{
		// Leave a small separating gap for the next angular cast. Starting
		// inside the same convex pair can hide a later hit as the support rotates.
		float invMassA = freeA ? storage.SolverInvMass(indexA) : 0.0f;
		float invMassB = freeB ? storage.SolverInvMass(indexB) : 0.0f;
		Vector2D correctionA = CcdTranslationAxes(indexA, manifold.normal * invMassA);
		Vector2D correctionB = CcdTranslationAxes(indexB, manifold.normal * invMassB);
		float total = Vector2D.Dot(manifold.normal, correctionA + correctionB);
		if (!(total > 0.0f))
			return;
		float clearance = Math.Min(manifold.MaxPenetration, 2.0f * PhysicsSettings.LinearSlop)
			+ PhysicsSettings.LinearSlop * 0.25f;
		ccdBodies[indexA].start += correctionA * (clearance / total);
		ccdBodies[indexB].start -= correctionB * (clearance / total);
	}

	private void SetCcdContactPose(int index, bool free, float duration)
	{
		CcdBody body = ccdBodies[index];
		storage.positions[index] = body.start;
		storage.rotations[index] = body.startRotation;
		if (free)
			return;

		float spin = body.motion.turn / duration;
		storage.angularVelocities[index] = spin;
		storage.velocities[index] = body.motion.move / duration
			+ Vector2D.Cross(spin, storage.ComOffset(index) - body.motion.localPivot.Rotate(body.startRotation));
	}

	private bool CcdPassesInternalEdges(int indexA, int indexB, int shapeA, int partA, int shapeB, int partB, double time)
	{
		bool staticA = storage.flags[indexA].HasFlag(.IsStatic);
		bool staticB = storage.flags[indexB].HasFlag(.IsStatic);
		if (!staticA && !staticB)
			return true;
		let tile = shapes.metas[staticA ? shapeA : shapeB].type;
		if (tile != .Box && tile != .Polygon)
			return true;

		ConvexSweepMotion a = ccdBodies[indexA].motion;
		ConvexSweepMotion b = ccdBodies[indexB].motion;
		int mover = staticA ? indexB : indexA;
		BodyTransform saved = .(storage.positions[mover], storage.rotations[mover]);
		BodyTransform pose = SweepPose(staticA ? b : a, time);
		storage.positions[mover] = pose.position;
		storage.rotations[mover] = pose.rotation;

		bool keep = true;
		if (RefreshCcdManifold(indexA, indexB, shapeA, partA, shapeB, partB, time, var manifold))
		{
			Vector2D normal = manifold.normal;
			keep = RemoveInternalEdge(ref manifold, true);
			if (keep && manifold.normal != normal)
			{
				Vector2D point = manifold.points[0].position;
				Vector2D relative = a.move - b.move + Vector2D.Cross(a.turn, point - SweepPivot(a, time))
					- Vector2D.Cross(b.turn, point - SweepPivot(b, time));
				keep = Vector2D.Dot(relative, manifold.normal) < -TouchTolerance;
			}
		}
		storage.positions[mover] = saved.position;
		storage.rotations[mover] = saved.rotation;
		return keep;
	}

	private bool RefreshCcdManifold(int indexA, int indexB, int shapeA, int partA, int shapeB, int partB,
		double time, out ContactManifold manifold)
	{
		if (CollisionDetector.[Friend]DetectImpact(storage, shapeA, partA, shapeB, partB, out manifold))
			return true;

		// The angular cast can confirm contact inside its proximity band,
		// where the overlap-only narrowphase still returns no manifold.
		ConvexSweepMotion a = ccdBodies[indexA].motion;
		ConvexSweepMotion b = ccdBodies[indexB].motion;
		ProxyDistance witness = SweepDistance(shapeA, partA, a, shapeB, partB, b, time, let upper);
		if (!(Math.Abs(witness.distance) < float.MaxValue && witness.normal.LengthSquared > 0.5f))
			return false;

		manifold.normal = witness.normal;
		Vector2D point = SweepPivot(a, time) + (witness.pointA + witness.pointB) * 0.5f;
		manifold.AddPoint(point, -witness.distance, 0);
		CollisionDetector.StampPair(storage, storage.GetId(indexA), storage.GetId(indexB), shapeA, shapeB, ref manifold);
		return true;
	}

	private void UpdateCcdRemainder(int index, float remaining)
	{
		Vector2D velocity = storage.velocities[index];
		float spin = storage.angularVelocities[index];
		BodyStorage.ClampSpeeds(storage.extras[index], ref velocity, ref spin);
		velocity = CcdTranslationAxes(index, velocity);
		if (storage.flags[index].HasFlag(.FreezeRotation))
			spin = 0.0f;
		storage.velocities[index] = velocity;
		storage.angularVelocities[index] = spin;

		var body = ref ccdBodies[index];
		body.redirected = true;
		float angle = body.startRotation + spin * remaining;
		Vector2D pivot = storage.MotionLocalPivot(index);
		Vector2D end = body.start + velocity * remaining;
		if (pivot != .Zero)
			end += pivot.Rotate(body.startRotation) - pivot.Rotate(angle);
		if (!IsFinite(end) || !IsFinite(angle))
		{
			ccdUnresolved++;
			FreezeCcdBody(index);
			return;
		}
		body.end = .(end, angle);
	}

	private Vector2D CcdTranslationAxes(int index, Vector2D value)
	{
		BodyFlags flags = storage.flags[index];
		return .(flags.HasFlag(.LockX) ? 0.0f : value.x, flags.HasFlag(.LockY) ? 0.0f : value.y);
	}

	private void StopUnresolvedCcdPair(int indexA, int indexB)
	{
		ccdUnresolved++;
		if (IsCcdMover(indexA))
			FreezeCcdBody(indexA);
		if (IsCcdMover(indexB))
			FreezeCcdBody(indexB);
	}
}

using System;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

extension PhysicsWorld
{
	private void BuildAngularBounds(int index, ref CcdBody body)
	{
		ConvexProxy child = default;
		for (int shape = shapes.GetFirstShapeIndex(index); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
		{
			for (int part = 0; part < PartCount(shape); part++)
			{
				BuildShapeProxyAt(shape, part, .Zero, 0.0f, ref child, let front);
				float reach = AngularReach(ref child, body.motion);
				if (!(reach <= float.MaxValue))
				{
					body.unbounded = true;
					return;
				}
				if (reach == 0.0f)
					continue;
				if (!ConvexSweep.TryBounds(ref child, body.motion, let orbit))
				{
					body.unbounded = true;
					return;
				}
				body.swept = body.swept.Combined(orbit);
				body.angularTravel = Math.Max(body.angularTravel, reach * Math.Min(Math.Abs(body.motion.turn), 2.0f));
			}
		}
	}

	private static float AngularReach(ref ConvexProxy child, ConvexSweepMotion motion)
	{
		if (motion.turn == 0.0f)
			return 0.0f;
		float reachSquared = 0.0f;
		for (int point = 0; point < child.count; point++)
			reachSquared = Math.Max(reachSquared, (child.points[point] - motion.localPivot).LengthSquared);
		return Math.Sqrt(reachSquared);
	}

	private static float SweepAngle(ConvexSweepMotion motion, double time) => (float)((double)motion.angle + motion.turn * time);

	private static Vector2D SweepPivot(ConvexSweepMotion motion, double time)
	{
		return .((float)(motion.start.x + motion.move.x * time), (float)(motion.start.y + motion.move.y * time));
	}

	private static Vector2D RelativeSweepPivot(ConvexSweepMotion a, ConvexSweepMotion b, double time)
	{
		return .((float)(((double)b.start.x - a.start.x) + ((double)b.move.x - a.move.x) * time),
			(float)(((double)b.start.y - a.start.y) + ((double)b.move.y - a.move.y) * time));
	}

	private static BodyTransform SweepPose(ConvexSweepMotion motion, double time)
	{
		float angle = SweepAngle(motion, time);
		Vector2D pivot = SweepPivot(motion, time);
		return .(motion.localPivot == .Zero ? pivot : pivot - motion.localPivot.Rotate(angle), angle);
	}

	private bool AngularTimeOfImpact(int indexA, int shapeA, int partA, int indexB, int shapeB, int partB,
		bool sensor, bool fastLinear, float halfWidthA, out double time, out bool confirmed, out ContactModification material)
	{
		time = 1.0;
		confirmed = true;
		material = .();
		CcdBody a = ccdBodies[indexA];
		CcdBody b = ccdBodies[indexB];
		ConvexProxy childA = default;
		ConvexProxy childB = default;
		BuildShapeProxyAt(shapeA, partA, .Zero, 0.0f, ref childA, let frontA);
		BuildShapeProxyAt(shapeB, partB, .Zero, 0.0f, ref childB, let frontB);
		float reachA = AngularReach(ref childA, a.motion);
		float reachB = AngularReach(ref childB, b.motion);
		float linearTime = 0.0f;
		float upper;
		if (reachA == 0.0f && reachB == 0.0f)
		{
			if (!fastLinear || !TimeOfImpact(shapeA, partA, a, shapeB, partB, b, halfWidthA, sensor, out linearTime, out confirmed))
				return false;
			time = linearTime;
			if (sensor)
			{
				ProxyDistance overlap = SweepDistance(shapeA, partA, a.motion, shapeB, partB, b.motion, time, out upper);
				return upper <= 0.0f && overlap.distance < 0.0f;
			}
			return SweepStops(indexA, shapeA, partA, indexB, shapeB, partB, linearTime, out material);
		}

		ConvexSweepResult result = ConvexSweep.Cast(ref childA, a.motion, ref childB, b.motion);
		NoteToiWork(result.iterations, result.iterationLimit);
		if (result.status == .Clear)
			return false;

		ShapeMeta metaA = shapes.metas[shapeA];
		ShapeMeta metaB = shapes.metas[shapeB];
		if (result.fraction == 0.0 && result.status == .Contact
			&& SweepDistance(shapeA, partA, a.motion, shapeB, partB, b.motion, 0.0, out upper).distance <= 0.0f)
		{
			if (sensor)
				return false;
			ProxyDistance contact = result.contact;
			Vector2D relative = a.motion.move - b.motion.move + Vector2D.Cross(a.motion.turn, contact.pointA)
				- Vector2D.Cross(b.motion.turn, contact.pointB - RelativeSweepPivot(a.motion, b.motion, 0.0));
			float approach = (a.redirected || b.redirected) ? TouchTolerance : PhysicsSettings.LinearSlop;
			if (Vector2D.Dot(relative, contact.normal) >= -approach)
			{
				// The closest rotating point can be separating while the
				// translating core still moves through the obstacle.
				if (!fastLinear || !TimeOfImpact(shapeA, partA, a, shapeB, partB, b, halfWidthA, false,
					out linearTime, out confirmed))
					return false;
				time = linearTime;
				return SweepStops(indexA, shapeA, partA, indexB, shapeB, partB, linearTime, out material);
			}
		}

		confirmed = result.status == .Contact;
		time = result.fraction;
		if (sensor && !confirmed)
			return false;

		bool directional = frontA != .Zero || frontB != .Zero
			|| (!sensor && (metaA.oneWayDirection != .Zero || metaB.oneWayDirection != .Zero));
		ProxyDistance hit = result.contact;
		if (!confirmed && (directional || contactFilter != null))
			hit = SweepDistance(shapeA, partA, a.motion, shapeB, partB, b.motion, time, out upper);

		float angleA = SweepAngle(a.motion, time);
		float angleB = SweepAngle(b.motion, time);
		if (directional)
		{
			Vector2D pivotDelta = RelativeSweepPivot(a.motion, b.motion, time);
			Vector2D relative = a.motion.move - b.motion.move
				+ Vector2D.Cross(a.motion.turn, hit.pointA) - Vector2D.Cross(b.motion.turn, hit.pointB - pivotDelta);
			if (frontA != .Zero)
			{
				Vector2D front = frontA.Rotate(angleA);
				if (Vector2D.Dot(-hit.normal, front) <= 0.0f || Vector2D.Dot(relative, front) <= 0.0f)
					return false;
			}
			if (frontB != .Zero)
			{
				Vector2D front = frontB.Rotate(angleB);
				if (Vector2D.Dot(hit.normal, front) <= 0.0f || Vector2D.Dot(relative, front) >= 0.0f)
					return false;
			}

			if (!sensor)
			{
				if (metaA.oneWayDirection != .Zero && (!WithinOneWayArc(metaA, angleA, -hit.normal, let directionA)
					|| Vector2D.Dot(relative, directionA) <= 0.0f))
					return false;
				if (metaB.oneWayDirection != .Zero && (!WithinOneWayArc(metaB, angleB, hit.normal, let directionB)
					|| Vector2D.Dot(relative, directionB) >= 0.0f))
					return false;
			}
		}

		if (!sensor)
		{
			material = MakeModification(indexA, shapeA, indexB, shapeB, hit.normal,
				SweepPivot(a.motion, time) + hit.pointB);
			if (!SweepFilter(metaA, metaB, ref material))
				return false;
		}
		if (!confirmed || (!sensor && time == 0.0))
			return true;

		// The cast's proximity band can end just outside the narrowphase. Probe
		// a bounded distance into the encounter for next tick's discrete solver.
		// For sensors, record only an actual overlap and use its time for cutoff.
		double speed = (a.motion.move - b.motion.move).Length
			+ (double)reachA * Math.Abs(a.motion.turn) + (double)reachB * Math.Abs(b.motion.turn);
		double allowance = sensor ? 0.01 : Math.Min(PhysicsSettings.LinearSlop * 1.5, halfWidthA * 0.25);
		double[5] scales = .(1.0, 0.25, 0.0625, 0.015625, 0.0);
		for (int sample = 0; sample < scales.Count; sample++)
		{
			double probe = result.fraction + scales[sensor ? scales.Count - sample - 1 : sample] * allowance / speed;
			if (!(probe < 1.0))
				continue;
			ProxyDistance overlap = SweepDistance(shapeA, partA, a.motion, shapeB, partB, b.motion, probe, out upper);
			if (upper <= (sensor ? 0.0f : 0.000001f) && overlap.distance < -0.00001f)
			{
				time = probe;
				return true;
			}
		}
		return !sensor;
	}

	private ProxyDistance SweepDistance(int shapeA, int partA, ConvexSweepMotion a,
		int shapeB, int partB, ConvexSweepMotion b, double time, out float upper)
	{
		float angleA = SweepAngle(a, time);
		float angleB = SweepAngle(b, time);
		Vector2D relative = RelativeSweepPivot(a, b, time);
		ConvexProxy proxyA = default;
		ConvexProxy proxyB = default;
		BuildShapeProxyAt(shapeA, partA, -a.localPivot.Rotate(angleA), angleA, ref proxyA, let frontA);
		BuildShapeProxyAt(shapeB, partB, relative - b.localPivot.Rotate(angleB), angleB, ref proxyB, let frontB);
		upper = 0.0f;
		return ConvexDistance.Compute(&proxyA, .Zero, &proxyB, &upper);
	}
}

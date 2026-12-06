using System;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Globals;

namespace Stampede2D;

// The input proxy is in body-origin space and includes the child's offset.
// Static and kinematic motions can use the body origin as the pivot.
struct ConvexSweepMotion
{
	public Vector2D localPivot;
	public Vector2D start;
	public Vector2D move;
	public float angle;
	public float turn;

	public this(Vector2D localPivot, Vector2D start, Vector2D move, float angle, float turn)
	{
		this.localPivot = localPivot;
		this.start = start;
		this.move = move;
		this.angle = angle;
		this.turn = turn;
	}
}

enum ConvexSweepStatus
{
	Unresolved,
	Clear,
	Contact
}

struct ConvexSweepResult
{
	public ConvexSweepStatus status;
	public double fraction;
	public int iterations;
	public bool iterationLimit;
	// At Contact, witnesses are relative to A's pivot at fraction.
	// At Unresolved, fraction is the last certified safe cutoff, or zero.
	public ProxyDistance contact;
}

static class ConvexSweep
{
	public const int MaxIterations = 32;
	private const double TwoPi = 6.28318530717958647692;
	// Keep float GJK cross products and double angle reduction in range.
	private const double MaxQueryScale = 100000000.0;
	// Covers float pose and support error, including the trig polynomials.
	private const double ErrorScale = 0.000008;

	public static bool TryBounds(ref ConvexProxy child, ConvexSweepMotion motion, out AABB bounds)
	{
		bounds = default;
		ConvexProxy centered;
		double reach;
		if (!TryCenter(ref child, motion, out centered, out reach))
			return false;

		double endX = (double)motion.start.x + motion.move.x;
		double endY = (double)motion.start.y + motion.move.y;
		double radius = reach + centered.radius;
		// Round outwards before storing the double bounds in float coordinates.
		double scale = radius + Math.Max(Math.Max(Math.Abs(endX), Math.Abs(endY)),
			Math.Max(Math.Abs(motion.start.x), Math.Abs(motion.start.y)));
		double pad = Math.Max(1e-44, ErrorScale * scale);
		double minX = Math.Min(motion.start.x, endX) - radius - pad;
		double minY = Math.Min(motion.start.y, endY) - radius - pad;
		double maxX = Math.Max(motion.start.x, endX) + radius + pad;
		double maxY = Math.Max(motion.start.y, endY) + radius + pad;
		if (!(minX >= -float.MaxValue && minY >= -float.MaxValue && maxX <= float.MaxValue && maxY <= float.MaxValue))
			return false;

		bounds = .(.((float)minX, (float)minY), .((float)maxX, (float)maxY));
		return true;
	}

	public static ConvexSweepResult Cast(ref ConvexProxy childA, ConvexSweepMotion a,
		ref ConvexProxy childB, ConvexSweepMotion b, int iterations = MaxIterations)
	{
		ConvexSweepResult result = default;
		ConvexProxy centeredA, centeredB;
		double reachA, reachB;
		if (!TryCenter(ref childA, a, out centeredA, out reachA))
			return result;
		if (!TryCenter(ref childB, b, out centeredB, out reachB))
			return result;
		if (Math.Abs(a.angle) + (double)Math.Abs(a.turn) > MaxQueryScale
			|| Math.Abs(b.angle) + (double)Math.Abs(b.turn) > MaxQueryScale)
			return result;

		double startX = (double)b.start.x - a.start.x;
		double startY = (double)b.start.y - a.start.y;
		double moveX = (double)b.move.x - a.move.x;
		double moveY = (double)b.move.y - a.move.y;
		if (Math.Abs(startX) + Math.Abs(startY) + Math.Abs(moveX) + Math.Abs(moveY) > MaxQueryScale)
			return result;
		// Inflating a core by a disk adds no angular closing speed along a fixed axis.
		double angularClosing = reachA * Math.Abs(a.turn) + reachB * Math.Abs(b.turn);
		double extent = reachA + reachB + centeredA.radius + centeredB.radius;
		double fraction = 0.0;
		int budget = Math.Min(iterations, MaxIterations);
		int i = 0;
		for (; i < budget; i++)
		{
			double x = startX + moveX * fraction;
			double y = startY + moveY * fraction;
			double scale = extent + Math.Abs(x) + Math.Abs(y);
			if (scale > MaxQueryScale)
				break;
			double error = ErrorScale * (1.0 + scale);

			ConvexProxy proxyA = Pose(ref centeredA, a, fraction, .Zero);
			ConvexProxy proxyB = Pose(ref centeredB, b, fraction, .((float)x, (float)y));
			result.iterations++;
			float upperSeparation = 0.0f;
			ProxyDistance contact = ConvexDistance.Compute(&proxyA, .Zero, &proxyB, &upperSeparation);
			if (!(contact.normal.LengthSquared > 0.5f && contact.normal.LengthSquared < 1.5f)
				|| !IsFinite(contact.pointA) || !IsFinite(contact.pointB))
				break;
			if (upperSeparation <= 1.5 * error)
			{
				result.status = .Contact;
				result.fraction = fraction;
				result.contact = contact;
				return result;
			}

			// Any fixed axis supplies a lower bound, even with approximate GJK
			// witnesses. Use opposing supports, never the witness distance, to advance.
			Vector2D axis = contact.normal;
			double gap = SeparationOn(ref proxyA, ref proxyB, axis) - error;
			if (gap < 0.5 * upperSeparation)
			{
				// A tiny component in a GJK witness normal can select an
				// endpoint far away on a long face. Try the exact edge normals
				// before giving up on a separating plane.
				TryEdgeAxes(ref proxyA, ref proxyB, ref axis, ref gap, error, false);
				TryEdgeAxes(ref proxyB, ref proxyA, ref axis, ref gap, error, true);
			}
			if (!(gap > 0.0))
				break;

			double closing = (moveX * axis.x + moveY * axis.y) / Math.Sqrt(Dot(axis, axis)) + angularClosing;
			// Account for rounding in the projection of relative translation.
			closing += 1e-14 * (Math.Abs(moveX) + Math.Abs(moveY) + angularClosing);
			if (gap > Math.Max(0.0, closing) * (1.0 - fraction))
			{
				result.status = .Clear;
				result.fraction = 1.0;
				return result;
			}

			// Keep the cutoff just inside the proved interval, including at t=1.
			double next = fraction + 0.99 * gap / closing;
			if (!(next > fraction && next < 1.0))
				break;
			fraction = next;
			result.fraction = next;
		}
		result.iterationLimit = i == budget;
		return result;
	}

	// Pair identity is already canonicalized in PairState order.
	public static bool Precedes(double fraction, PairState pair, int partA, int partB,
		double otherFraction, PairState otherPair, int otherPartA, int otherPartB)
	{
		if (!(fraction >= 0.0 && fraction <= 1.0))
			return false;
		if (!(otherFraction >= 0.0 && otherFraction <= 1.0))
			return true;
		if (fraction != otherFraction)
			return fraction < otherFraction;
		if (pair < otherPair)
			return true;
		if (otherPair < pair)
			return false;
		return partA != otherPartA ? partA < otherPartA : partB < otherPartB;
	}

	private static bool TryCenter(ref ConvexProxy child, ConvexSweepMotion motion, out ConvexProxy centered, out double reach)
	{
		centered = default;
		reach = 0.0;
		if (child.count < 1 || child.count > PolygonShape.MaxVertices
			|| !(child.radius >= 0.0f && child.radius <= float.MaxValue)
			|| !IsFinite(motion.localPivot) || !IsFinite(motion.start) || !IsFinite(motion.move)
			|| !(Math.Abs(motion.angle) <= float.MaxValue && Math.Abs(motion.turn) <= float.MaxValue))
			return false;

		centered.radius = child.radius;
		for (int i < child.count)
		{
			double x = (double)child.points[i].x - motion.localPivot.x;
			double y = (double)child.points[i].y - motion.localPivot.y;
			double length = Math.Sqrt(x * x + y * y);
			if (!(length <= float.MaxValue))
				return false;
			reach = Math.Max(reach, length);
			centered.Add(.((float)x, (float)y));
		}
		return true;
	}

	private static ConvexProxy Pose(ref ConvexProxy centered, ConvexSweepMotion motion, double fraction, Vector2D position)
	{
		float angle = (float)(((double)motion.angle + motion.turn * fraction) % TwoPi);
		float sin = PhysicsMath.Sin(angle);
		float cos = PhysicsMath.Cos(angle);
		ConvexProxy proxy = default;
		proxy.radius = centered.radius;
		for (int i < centered.count)
		{
			Vector2D point = centered.points[i];
			proxy.Add(position + .(point.x * cos - point.y * sin, point.x * sin + point.y * cos));
		}
		return proxy;
	}

	private static bool IsFinite(Vector2D value) => Math.Abs(value.x) <= float.MaxValue && Math.Abs(value.y) <= float.MaxValue;

	private static double SeparationOn(ref ConvexProxy a, ref ConvexProxy b, Vector2D axis)
	{
		return (-MaxProjection(ref a, -axis) - MaxProjection(ref b, axis)) / Math.Sqrt(Dot(axis, axis))
			- ((double)a.radius + b.radius);
	}

	private static void TryEdgeAxes(ref ConvexProxy a, ref ConvexProxy b, ref Vector2D axis, ref double gap, double error, bool swap)
	{
		int edges = a.count == 2 ? 1 : a.count;
		for (int i = 0; i < edges; i++)
		{
			Vector2D edge = a.points[(i + 1) % a.count] - a.points[i];
			if (!(Dot(edge, edge) > 0.0))
				continue;
			Vector2D n = edge.Perp;
			double forward = SeparationOn(ref a, ref b, n) - error;
			if (forward > gap)
			{
				axis = swap ? -n : n;
				gap = forward;
			}
			double backward = SeparationOn(ref a, ref b, -n) - error;
			if (backward > gap)
			{
				axis = swap ? n : -n;
				gap = backward;
			}
		}
	}

	private static double MaxProjection(ref ConvexProxy proxy, Vector2D axis)
	{
		double projection = Dot(proxy.points[0], axis);
		for (int i = 1; i < proxy.count; i++)
			projection = Math.Max(projection, Dot(proxy.points[i], axis));
		return projection;
	}

	private static double Dot(Vector2D a, Vector2D b) => (double)a.x * b.x + (double)a.y * b.y;
}

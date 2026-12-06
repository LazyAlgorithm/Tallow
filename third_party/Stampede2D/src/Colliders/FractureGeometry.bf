using System;

namespace Stampede2D.Colliders;

public static class FractureGeometry
{
	public const double MinimumFragmentArea = 0.0001;
	private const double RelativeAreaTolerance = 0.00001;

	// Splits a single zero-radius, strictly convex CCW ring in local coordinates.
	// The directed infinite line orders the children by negative then positive
	// cross product. A miss, tangent, edge-only cut, or invalid child returns
	// false with both outputs defaulted. Each successful child is one collider.
	public static bool TrySplit(PolygonShape source, Vector2D start, Vector2D end,
		out PolygonShape negative, out PolygonShape positive)
	{
		negative = default;
		positive = default;

		if (!source.IsValid() || source.radius != 0.0f || !IsFinite(start) || !IsFinite(end)
			|| SamePoint(start, end))
			return false;

		var source;
		Span<Vector2D> input = .(&source.vertices[0], source.count);
		if (!TryCreateCCW(input, source, ?))
			return false;

		double dx = (double)end.x - start.x;
		double dy = (double)end.y - start.y;
		double offset = (double)start.x * end.y - (double)start.y * end.x;
		double[PolygonShape.MaxVertices] sides = .();
		bool hasNegative = false;
		bool hasPositive = false;
		Vector2D lower = input[0];
		Vector2D upper = input[0];
		for (int i = 0; i < input.Length; i++)
		{
			Vector2D point = input[i];
			sides[i] = dx * point.y - dy * point.x + offset;
			hasNegative |= sides[i] < 0.0;
			hasPositive |= sides[i] > 0.0;
			lower = .(Math.Min(lower.x, point.x), Math.Min(lower.y, point.y));
			upper = .(Math.Max(upper.x, point.x), Math.Max(upper.y, point.y));
		}
		if (!hasNegative || !hasPositive)
			return false;

		// Moving either crossing by one float rounding step can distort the ring.
		// Bound the area swept by those displacements using the box extent.
		double extent = ((double)upper.x - lower.x) + ((double)upper.y - lower.y);
		double maxCrossingError = MeasureArea(input) * RelativeAreaTolerance / (2.0 * extent);

		// At most two new vertices are generated on a strictly convex ring.
		Vector2D[PolygonShape.MaxVertices + 2] negativePoints = .();
		Vector2D[PolygonShape.MaxVertices + 2] positivePoints = .();
		int negativeCount = 0;
		int positiveCount = 0;
		int seamCount = 0;
		for (int i = 0; i < input.Length; i++)
		{
			int next = (i + 1) % input.Length;
			Vector2D vertex = input[i];
			double side = sides[i];
			double nextSide = sides[next];
			if (side == 0.0 && ++seamCount > 2)
				return false;
			if (side <= 0.0)
				Append(&negativePoints[0], ref negativeCount, vertex);
			if (side >= 0.0)
				Append(&positivePoints[0], ref positiveCount, vertex);

			if ((side < 0.0 && nextSide > 0.0) || (side > 0.0 && nextSide < 0.0))
			{
				if (++seamCount > 2)
					return false;
				double fraction = side / (side - nextSide);
				double x = vertex.x + fraction * ((double)input[next].x - vertex.x);
				double y = vertex.y + fraction * ((double)input[next].y - vertex.y);
				Vector2D crossing = .((float)x, (float)y);
				if (Math.Abs(x - crossing.x) + Math.Abs(y - crossing.y) > maxCrossingError)
					return false;
				Append(&negativePoints[0], ref negativeCount, crossing);
				Append(&positivePoints[0], ref positiveCount, crossing);
			}
		}

		PolygonShape first = default;
		PolygonShape second = default;
		if (seamCount != 2 || !TryCreateFragment(&negativePoints[0], negativeCount, source, out first)
			|| !TryCreateFragment(&positivePoints[0], positiveCount, source, out second))
			return false;

		negative = first;
		positive = second;
		return true;
	}

	private static bool IsFinite(Vector2D point)
	{
		return Math.Abs(point.x) <= float.MaxValue && Math.Abs(point.y) <= float.MaxValue;
	}

	private static bool SamePoint(Vector2D first, Vector2D second)
	{
		return first.x == second.x && first.y == second.y;
	}

	private static void Append(Vector2D* points, ref int count, Vector2D point)
	{
		if (count == 0 || !SamePoint(points[count - 1], point))
			points[count++] = point;
	}

	private static bool TryCreateCCW(Span<Vector2D> points, PolygonShape source, out PolygonShape shape)
	{
		return PolygonShape.TryCreate(points, out shape, source.restitution, source.friction)
			&& SamePoint(points[0], shape.vertices[0]);
	}

	private static bool TryCreateFragment(Vector2D* points, int count, PolygonShape source, out PolygonShape shape)
	{
		shape = default;
		var count;
		if (count > 1 && SamePoint(points[0], points[count - 1]))
			count--;
		if (count < PolygonShape.MinVertices || count > PolygonShape.MaxVertices)
			return false;
		Span<Vector2D> vertices = .(points, count);
		return MeasureArea(vertices) >= MinimumFragmentArea && TryCreateCCW(vertices, source, out shape);
	}

	private static double MeasureArea(Span<Vector2D> points)
	{
		double area = 0.0;
		for (int i = 1; i < points.Length - 1; i++)
		{
			double ax = (double)points[i].x - points[0].x;
			double ay = (double)points[i].y - points[0].y;
			double bx = (double)points[i + 1].x - points[0].x;
			double by = (double)points[i + 1].y - points[0].y;
			area += ax * by - ay * bx;
		}
		return 0.5 * area;
	}
}

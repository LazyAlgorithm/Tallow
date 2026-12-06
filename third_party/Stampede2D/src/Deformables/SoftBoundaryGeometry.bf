using System;

namespace Stampede2D;

static class SoftBoundaryGeometry
{
	private const float TouchTolerance = 0.00001f;
	private const int SweepIterations = 24;

	// Both particle centers and the proxy are relative to the rigid COM.
	public static bool Clip(ref ConvexProxy shape, Vector2D start, ref Vector2D end, float radius, out ProxyDistance contact)
	{
		contact = default;
		Vector2D travel = end - start;
		float time = 0;
		for (int i = 0; i < SweepIterations; i++)
		{
			contact = Distance(ref shape, start + travel * time);
			float gap = contact.distance - radius;
			if (gap <= TouchTolerance)
				break;

			float closing = -Vector2D.Dot(travel, contact.normal);
			// The current supporting plane separates the entire remaining path.
			if (closing <= 0 || gap > (1 - time) * closing)
				return false;

			float next = time + gap / closing;
			if (next <= time)
				break;
			time = Math.Min(1, next);
		}

		// Keep the end on the entry side, even if it ended beyond the far face.
		// The last supporting plane also gives a conservative fallback at the cap.
		float depth = radius - Vector2D.Dot(end - contact.pointB, contact.normal);
		if (depth > 0)
			end += contact.normal * depth;
		ProxyDistance atEnd = Distance(ref shape, end);
		if (atEnd.distance <= radius + TouchTolerance && Vector2D.Dot(contact.normal, atEnd.normal) > 0.99999f)
			contact = atEnd;
		return true;
	}

	private static Vector2D ClosestOnEdge(Vector2D point, Vector2D a, Vector2D edge)
	{
		float lengthSquared = edge.LengthSquared;
		if (lengthSquared == 0)
			return a;
		return a + edge * Math.Clamp(Vector2D.Dot(point - a, edge) / lengthSquared, 0, 1);
	}

	private static ProxyDistance Distance(ref ConvexProxy shape, Vector2D point)
	{
		if (shape.count <= 2)
		{
			Vector2D edge = shape.count == 2 ? shape.points[1] - shape.points[0] : .Zero;
			Vector2D nearest = ClosestOnEdge(point, shape.points[0], edge);
			Vector2D offset = point - nearest;
			float distance = offset.Length;
			Vector2D normal = distance > 0 ? offset / distance : edge.Perp.Normalized;
			if (normal == .Zero)
				normal = .(1, 0);
			return .{ distance = distance - shape.radius, normal = normal, pointB = nearest + normal * shape.radius };
		}

		float faceGap = -float.MaxValue;
		float nearestSquared = float.MaxValue;
		Vector2D faceNormal = .Zero;
		Vector2D nearestPoint = .Zero;
		for (int i = 0; i < shape.count; i++)
		{
			Vector2D a = shape.points[i];
			Vector2D edge = shape.points[(i + 1) % shape.count] - a;
			float length = edge.Length;
			if (length == 0)
				continue;
			Vector2D normal = -edge.Perp / length;
			float gap = Vector2D.Dot(point - a, normal);
			if (gap > faceGap)
			{
				faceGap = gap;
				faceNormal = normal;
			}
			Vector2D nearest = ClosestOnEdge(point, a, edge);
			float squared = (point - nearest).LengthSquared;
			if (squared < nearestSquared)
			{
				nearestSquared = squared;
				nearestPoint = nearest;
			}
		}
		if (faceGap <= 0)
			return .{ distance = faceGap, normal = faceNormal, pointB = point - faceNormal * faceGap };

		Vector2D offset = point - nearestPoint;
		float distance = offset.Length;
		if (distance == 0)
			return .{ distance = faceGap, normal = faceNormal, pointB = nearestPoint };
		return .{ distance = distance, normal = offset / distance, pointB = nearestPoint };
	}
}
